const std = @import("std");
const FontShorthandModule = @import("font_shorthand.zig");
const FontShorthand = FontShorthandModule.FontShorthand;
const fontBoundaryError = FontShorthandModule.fontBoundaryError;
const vars = @import("variables.zig");
pub const RegisteredProperties = vars.registered;
pub const customName = vars.isName;
pub const SpecifiedAnswer = @import("cssom_values.zig").Answer;
const cssom_values = @import("cssom_values.zig");
const PassiveTransition = @import("initial_passive_transition.zig");
pub const ColorCSSOM = @import("color_cssom.zig");

pub fn specifiedValue(property: []const u8, raw: []const u8) cssom_values.Answer {
    if (!ColorCSSOM.isProperty(property) or cssom_values.gapRuleInitial(property) != null) return cssom_values.specified(property, raw);
    return switch (ColorCSSOM.specified(raw)) {
        .invalid => .invalid,
        .unsupported => .unsupported,
        .valid => |serialized| .{ .valid = .{ .bytes = serialized.bytes, .len = serialized.len } },
    };
}
pub const StaticBackground = @import("static_background.zig");
pub const parseFontNumber = font.number;
pub const Columns = @import("multicol_values.zig");
const font = @import("font_length.zig");
pub const fixedFontViewport = font.Viewport.fixed;
pub const initial_font_px = font.initial_px;
pub const FontViewport = font.Viewport;

pub const max_source = 16 * 1024;
pub const max_linked_source = 256 * 1024;
pub const max_rules = 32;
pub const max_selector_classes = 4;
pub const max_selector_bytes = 256;
pub const max_ident_bytes = 64;
pub const max_declarations = 8;
// Exact compact parsing updates one winner per understood property. More
// ordinary declarations cost a bounded second scan, not per-entry storage.
const max_compact_ordinary_declarations = 16;
const max_certified_ordinary_declarations = 32;
const max_static_identity_declarations = 2;
const max_compact_custom_declarations = 512;
pub const max_element_classes = 16;
pub const max_archive_classes = 24;
pub const max_react_archive_classes = 32;
pub const max_broad_archive_classes = 64;

pub fn elementClassLimit(archive: bool, react: bool, broad: bool) usize {
    if (!archive) return max_element_classes;
    if (broad) return max_broad_archive_classes;
    if (react) return max_react_archive_classes;
    return max_archive_classes;
}
const max_react_archive_svg_d = 4096;
pub const max_archive_class_bytes = 128;
const max_archive_attribute_value = 3072;

pub const ParseError = error{
    SourceLimit,
    RuleLimit,
    SelectorLimit,
    DeclarationLimit,
    InvalidSyntax,
    UnsupportedSelector,
    UnsupportedProperty,
    UnprovenConditionalRule,
    UnsupportedValue,
    UnsupportedUsedIntrinsicBlockSize,
    UnprovedIntrinsicBlockSuppression,
    UnprovedBackgroundImageRoute,
    UnsupportedPropertyRegistration,
    UnsupportedAlphaColor,
    VariableLimit,
    UnsupportedFractionalGeometry,
    ComputedLengthLimit,
    MissingFontViewport,
    UncertifiedComputedValue,
    ComputedLineHeightLimit,
    ComputedFontFamilyLimit,
    ComputedTextStyleLimit,
};

pub const Float = enum { none, left, right };
pub const Clear = enum { none, left, right, both };

pub const TableDisplayRole = enum { table, row, data_cell };
pub const Display = enum {
    block,
    inline_box,
    inline_block,
    none,
    flex,
    inline_flex,
    grid,
    inline_grid,
    flow_root,
    contents,
    table,
    inline_table,
    table_row,
    table_cell,
    list_item,

    pub fn tableRole(self: Display) ?TableDisplayRole {
        return switch (self) {
            .table, .inline_table => .table,
            .table_row => .row,
            .table_cell => .data_cell,
            else => null,
        };
    }
};
pub const Grid = @import("grid_values.zig");
const Flex = @import("flex_values.zig");
pub const FlexDirection = Flex.Direction;
pub const FlexWrap = Flex.Wrap;
pub const JustifyContent = Flex.Justify;
pub const AlignItems = Flex.Align;
pub const JustifyItems = enum { normal, stretch, start, center, end };
pub const AlignSelf = Flex.SelfAlignment;
pub const FlexBasis = Flex.Basis;
pub const WhiteSpace = enum { normal, nowrap, pre, pre_wrap, pre_line, break_spaces };
pub const OverflowWrap = enum { normal, anywhere, break_word };
pub const WordBreak = enum { normal, break_all, break_word };
pub const TextWrapStyle = enum { auto, balance };
pub const TextWrapMode = enum {
    wrap,
    nowrap,

    fn ofWhiteSpace(value: WhiteSpace) TextWrapMode {
        return switch (value) {
            .nowrap, .pre => .nowrap,
            else => .wrap,
        };
    }

    fn combining(mode: TextWrapMode, basis: WhiteSpace) ParseError!WhiteSpace {
        if (mode == ofWhiteSpace(basis)) return basis;
        return switch (basis) {
            .normal, .nowrap => if (mode == .wrap) .normal else .nowrap,
            .pre, .pre_wrap => if (mode == .wrap) .pre_wrap else .pre,
            // Old bounded line strategies cannot express the nowrap versions
            // of break-spaces and preserve-breaks without losing behavior.
            .pre_line, .break_spaces => error.UncertifiedComputedValue,
        };
    }
};
const AnimationEffect = enum { none, possible };
const AnimationPlay = enum { running, paused };
/// Borrowed transaction-local active author keyframes. Only deterministic
/// t=0 sampling is admitted; this is not a running animation clock.
pub const InitialKeyframeSampler = struct {
    ctx: *const anyopaque,
    transform: *const fn (*const anyopaque, []const u8) ?Translate.Value,
};

const AnimationDelay = struct {
    seconds: [8]f64 = @splat(0),
    len: u8 = 1,

    fn parse(raw: []const u8) ParseError!AnimationDelay {
        return parseFor(raw, "animation-delay");
    }

    fn parseFor(raw: []const u8, property: []const u8) ParseError!AnimationDelay {
        const serial = cssom_values.timeValue(raw, property, true) catch return error.UnsupportedValue;
        var parts = std.mem.splitScalar(u8, serial.slice(), ',');
        var out: AnimationDelay = .{ .len = 0 };
        while (parts.next()) |piece| {
            const t = trim(piece);
            if (out.len == out.seconds.len or t.len < 2 or t[t.len - 1] != 's') return error.UnsupportedValue;
            const n = std.fmt.parseFloat(f64, t[0 .. t.len - 1]) catch return error.UnsupportedValue;
            if (!std.math.isFinite(n)) return error.UnsupportedValue;
            out.seconds[out.len] = n;
            out.len += 1;
        }
        if (out.len == 0) return error.UnsupportedValue;
        return out;
    }
};
pub const FontLigatures = enum { normal, none };
pub const FontSynthesis = @import("font_synthesis.zig");
pub const SvgShapeRendering = @import("svg_shape_rendering.zig").Mode;
pub const FontFeatures = @import("font_feature_settings.zig").Settings;
pub const FontNumeric = enum { normal, tabular };
pub const FontVariations = enum { normal };
pub const TextOverflow = enum { clip, ellipsis };
pub const ObjectFit = enum { fill, cover, contain };
pub const BoxSizing = enum { content_box, border_box };
pub const Color = struct { r: u8, g: u8, b: u8, a: u8 = 255 };
pub const Outline = @import("outline_value.zig");
pub const Visibility = enum { visible, hidden, collapse };

pub const ExteriorList = @import("exterior_shadow_stack.zig");
pub const BoxShadow = union(enum) {
    none,
    exterior_pair: [2]ExteriorList.Layer,
    observed_clipped_exterior: ExteriorList.ObservedExterior,
    inset: struct { spread: u32, x: i32 = 0, y: i32 = 0, color: Color },
    exterior: struct {
        x: font.Length,
        y: font.Length,
        blur: font.Length,
        spread: font.Length = .{ .magnitude = 0, .unit = .px },
        color: Color,
        source_slots: u8 = 1,
        live_source_mask: u8 = 1,

        pub fn exactRasterSubset(item: @This()) bool {
            return item.spread.magnitude == 0 and item.color.r == 0 and item.color.g == 0 and item.color.b == 0;
        }

        fn resolve(item: @This(), em: f64, rem: f64) ParseError!@This() {
            var out = item;
            inline for (.{ "x", "y", "blur", "spread" }) |name| {
                const n = @field(item, name).resolve(em, rem);
                if (!std.math.isFinite(n) or @abs(n) > 32768 or n != @trunc(n))
                    return error.UncertifiedComputedValue;
                @field(out, name) = .{ .magnitude = n, .unit = .px };
            }
            return out;
        }
    },
};
const Visual = @import("visual_values.zig");
pub const BorderSide = Visual.Side;
pub const BorderStyle = Visual.Style;
pub const BorderColor = union(enum) { rgb: Color, current_color, transparent };
pub const BorderEdge = struct {
    width: u32 = 0,
    style: BorderStyle = .none,
    color: BorderColor = .current_color,
};
pub const Borders = struct {
    edges: [4]BorderEdge = @splat(.{}),
    // The XHTML standards route keeps computed widths distinct from used
    // widths: inherited widths survive a parent border's none/hidden style.
    css_computed_widths: ?[4]u32 = null,
    style_explicit_mask: u4 = 0, // TRBL, one bit per side with known author-style reset.
    pub fn get(self: Borders, side: BorderSide) BorderEdge {
        return self.edges[@backingInt(side)];
    }
};

/// Per-document authored affine terms. The key stays no larger than the
/// existing payloads of Width/MarginLength/PaddingLength, so inactive
/// computed styles keep their existing footprint. Backing storage is
/// requested only from the real winning CSS computation.
pub const InlineMathStore = struct {
    pub const Key = enum(u16) { _ };
    const limit = 1024;
    allocator: std.mem.Allocator,
    entries: std.ArrayList(font.LengthPercentage) = .empty,
    /// Same owning document/revision as the existing ordinary style lease.
    /// Unknown is different from known zero. Never derive this from a descendant.
    line_root: RootLine = .unseen,
    /// Recovered static HTML may observe its already computed document
    /// root, but this is not a lease to solve mixed containing geometry.
    role: enum { geometry_and_line_root, line_root_only } = .geometry_and_line_root,

    const RootLine = union(enum) { unseen, unknown, definite: f64 };

    fn rootLinePx(self: *const InlineMathStore) ?f64 {
        return switch (self.line_root) {
            .definite => |px| px,
            else => null,
        };
    }

    noinline fn observeRootLine(self: *InlineMathStore, px: ?f64) ParseError!void {
        const selected: RootLine = if (px) |definite| .{ .definite = definite } else .unknown;
        if (self.line_root == .unseen) {
            self.line_root = selected;
        } else if (!std.meta.eql(self.line_root, selected)) return error.UncertifiedComputedValue;
    }

    pub fn value(self: *const InlineMathStore, key: Key) ?font.LengthPercentage {
        const k = @backingInt(key);
        return if (k < self.entries.items.len) self.entries.items[k] else null;
    }

    noinline fn append(self: *InlineMathStore, parts: font.LengthPercentage) ParseError!Key {
        if (self.role == .line_root_only) return error.UncertifiedComputedValue;
        if (self.entries.items.len == limit) return error.ComputedLengthLimit;
        const key: Key = @fromBackingInt(@intCast(self.entries.items.len));
        self.entries.append(self.allocator, parts) catch return error.ComputedLengthLimit;
        return key;
    }
};

pub const DecimalWidth = struct {
    significand: u64,
    scale: u8,
};
pub const Width = union(enum) { px: u32, percent: u32, fractional_px: DecimalWidth, fractional_percent: DecimalWidth, ordinary_affine: InlineMathStore.Key, min_content, max_content, fit_content, stretch };
pub const PaddingLength = union(enum) { px: u32, percent: f64, ordinary_affine: InlineMathStore.Key };

test "owned affine key never enlarges inherited common box-size storage" {
    const OldWidth = union(enum) {
        px: u32,
        percent: u32,
        fractional_px: DecimalWidth,
        fractional_percent: DecimalWidth,
        min_content,
        max_content,
        fit_content,
        stretch,
    };
    const OldMargin = union(enum) { px: i32, px64: i32, percent: i32, auto, cqw: f32 };
    const OldPadding = union(enum) { px: u32, percent: f64 };
    try std.testing.expectEqual(@sizeOf(?OldWidth), @sizeOf(?Width));
    try std.testing.expectEqual(@sizeOf(?OldMargin), @sizeOf(?MarginLength));
    try std.testing.expectEqual(@sizeOf(?OldPadding), @sizeOf(?PaddingLength));
}
pub const ContainerAxis = enum { inline_axis, block_axis, min_axis, max_axis };
pub const ContainerLength = struct { axis: ContainerAxis, units: f64 };
pub const Height = union(enum) { px: u32, fractional_px: f64, percent: u32, container_length: ContainerLength, auto, none, stretch, fit_content };

pub fn isFitHeight(value: ?Height) bool {
    return value != null and value.? == .fit_content;
}

pub const TabSize = struct { space_multiple: f64 };

pub const NativeInputParts = @import("native_input_parts.zig");
pub const GeneratedTarget = enum {
    before,
    after,
    first_letter,
    placeholder,
    archive_inactive_backdrop,
    selection,
    file_selector_button,
    ua_search_decoration,
    ua_search_cancel_button,
    ua_search_results_button,
    ua_search_results_decoration,
    ua_date_time_value,
    ua_datetime_edit,
    ua_datetime_fields,
    ua_datetime_text,
    ua_datetime_day,
    ua_datetime_hour,
    ua_datetime_minute,
    ua_datetime_month,
    ua_datetime_year,
    ua_datetime_week,
    ua_datetime_second,
    ua_datetime_millisecond,
    ua_datetime_meridiem,
    ua_calendar_picker,
    ua_inner_spin,
    ua_outer_spin,
    ua_slider_track,
    ua_slider_thumb,
    ua_color_swatch,
    ua_color_swatch_wrapper,
    ua_file_upload_button,
};
pub const directPunctuation = @import("unicode_punctuation.zig").directPunctuation;
pub const GeneratedContent = @import("generated_content.zig").Value;

const TextStyle = @import("text_style.zig");
pub const TextAlign = TextStyle.Align;
pub const TextAlignLast = TextStyle.LastAlign;
pub const TextTransform = enum { none, uppercase, lowercase, capitalize };
pub const TextDecorationLine = enum { none, underline };
pub const UnderlineLength = union(enum) { auto, px: i8, fractional_px: f64 };
pub const TextDecorationColor = union(enum) {
    current_color,
    rgba: Color,
    lab: SvgLab,

    pub fn resolve(self: TextDecorationColor, current: ?Color) ?UnderlineInk {
        return switch (self) {
            .current_color => if (current) |c| .{ .rgba = c } else null,
            .rgba => |c| .{ .rgba = c },
            .lab => |c| .{ .lab = c },
        };
    }
};
pub const UnderlineInk = union(enum) {
    rgba: Color,
    lab: SvgLab,

    pub fn isTransparent(self: UnderlineInk) bool {
        return self == .rgba and self.rgba.a == 0;
    }
};
pub const FontFamily = @import("font_family.zig");
pub const LineHeight = @import("line_height.zig");
pub const ColorScheme = @import("color_scheme.zig");
pub const SystemColor = @import("system_color.zig").SystemColor;

pub const PaintRadius = @import("paint_radius.zig");
pub const BackgroundClip = enum { border_box, padding_box, content_box };
pub const BackgroundAttachment = enum { scroll, fixed, local };
/// Non-none filter functions (even visually identity functions) need
/// separate stacking/isolation and containing-block semantics.
pub const PeelComposition = @import("peel_composition.zig");
pub const NativeGray = @import("grayscale.zig");
pub const OrderedDropShadow = @import("ordered_drop_shadow.zig");
pub const Filter = union(enum) { none, calibrated_peel10, calibrated_svg_rect2, ordered_drop_shadow: OrderedDropShadow.Chain };
pub const BackdropFilter = union(enum) {
    none,
    blur_saturate: struct { sigma_px: f32, saturation: f32 },
};

pub const Translate = @import("translate_values.zig");
pub const TransformOrigin = @import("transform_origin.zig");
pub const IndependentScale = @import("independent_scale.zig");
pub const ScalePaint = @import("scaled_paint_group.zig");
pub const TouchAction = @import("touch_action.zig");
pub const Scrollbar = @import("scrollbar_appearance.zig");
pub const AffineGeometry = @import("affine_matrix.zig");
pub const AxisExchange = @import("axis_exchange.zig");
pub const DiagonalTransform = @import("diagonal_transform.zig");
pub const SvgLab = @import("svg_vector_lab.zig").Lab;
pub const SvgFill = union(enum) { none, current_color, rgb: Color, vector_lab: SvgLab };
pub const SvgStrokeWidth = struct {
    scalar: f64,

    pub fn parse(raw: []const u8) ParseError!SvgStrokeWidth {
        const value = trim(raw);
        const digits = if (std.ascii.endsWithIgnoreCase(value, "px")) value[0 .. value.len - 2] else value;
        const scalar = font.number(digits) orelse return error.UnsupportedValue;
        if (scalar < 0 or scalar > 128) return error.UnsupportedValue;
        return .{ .scalar = scalar };
    }
};
pub const Clip = enum { auto, empty_rect };
pub const OrthogonalClip = @import("orthogonal_clip.zig");
pub const GroupPolygon = @import("group_polygon.zig");
pub const ClipPath = union(enum) { none, empty_border_box, polygon: OrthogonalClip.Shape, local_polygon: []const u8 };
pub const Position = enum {
    static,
    relative,
    absolute,
    sticky,
    fixed,
    pub fn outOfFlow(self: Position) bool {
        return self == .absolute or self == .fixed;
    }
};
pub const Offset = union(enum) { auto, px: i32, percent: i32, length_percentage: font.LengthPercentage };
pub const Stack = union(enum) { auto, level: i32 };
pub const Isolation = enum { auto, isolate };
pub const MixBlendMode = enum { normal, multiply, luminosity };
pub const SvgMaskType = enum { luminance, alpha };
pub const SvgMaskMode = enum {
    match_source,
    luminance,
    alpha,

    pub fn effective(self: SvgMaskMode, source: SvgMaskType) SvgMaskType {
        return switch (self) {
            .match_source => source,
            .luminance => .luminance,
            .alpha => .alpha,
        };
    }
};
pub const PassiveClipMargin = @import("passive_clip_margin.zig").Value;

pub const Overflow = enum {
    visible,
    clip,
    hidden,
    auto,
    scroll,

    pub fn scrollable(self: Overflow) bool {
        return self != .visible and self != .clip;
    }

    fn computeAgainst(self: Overflow, other: Overflow) Overflow {
        if (!other.scrollable()) return self;
        return switch (self) {
            .visible => .auto,
            else => self,
        };
    }
};

fn overflowValue(raw: []const u8) ParseError!Overflow {
    return keyword(raw, Overflow, &.{
        .{ "visible", .visible }, .{ "clip", .clip },    .{ "hidden", .hidden },
        .{ "auto", .auto },       .{ "overlay", .auto }, .{ "scroll", .scroll },
    });
}

fn overflowPair(raw: []const u8) ParseError![2]Overflow {
    const tokens = try Flex.gaps(raw);
    return .{ try overflowValue(tokens.row), try overflowValue(tokens.column) };
}

/// Retain the specified distinction between zero, a containing-block
/// percentage, and auto until flow assigns used margins.
pub const MarginLength = union(enum) {
    px: i32,
    px64: i32,
    percent: i32,
    auto,
    cqw: f32,
    ordinary_affine: InlineMathStore.Key,

    pub fn isZero(value: ?MarginLength) bool {
        const length = value orelse return true;
        return switch (length) {
            .px, .px64 => |px| px == 0,
            .percent => |percent| percent == 0,
            .auto => false,
            .cqw, .ordinary_affine => false, // must bind an actual containing size
        };
    }
};

pub const AspectRatio = @import("aspect_ratio.zig").Value;

pub const VerticalAlign = union(enum) { baseline, middle, top, bottom, px: i32, px64: i32 };
pub const BorderCollapse = enum { separate, collapse };
pub const CaptionSide = enum { top, bottom };
/// Canonical computed CSS value. Native theme selection is a separate step.
pub const Appearance = enum { none, auto, button };
pub const ContentVisibility = enum { visible, auto, hidden };
pub const IntrinsicHeight = struct { remembered: bool = false, fallback_px: ?u32 = null };
pub const Containment = @import("containment.zig").Value;
pub const ContainerType = enum { normal, inline_size, size };

pub const Style = struct {
    vertical_align: ?VerticalAlign = null,
    border_collapse: ?BorderCollapse = null,
    caption_side: ?CaptionSide = null,
    appearance: ?Appearance = null,
    container_type: ?ContainerType = null,
    contain: ?Containment = null,
    content_visibility: ?ContentVisibility = null,
    contain_intrinsic_height: ?IntrinsicHeight = null,
    contain_intrinsic_width: ?IntrinsicHeight = null,
    float: ?Float = null,
    clear: ?Clear = null,
    position: ?Position = null,
    clip: ?Clip = null,
    clip_path: ?ClipPath = null,
    fill: ?SvgFill = null,
    stroke: ?SvgFill = null,
    stroke_width: ?SvgStrokeWidth = null,
    border_top_left_radius: ?PaintRadius.Pair = null,
    border_top_right_radius: ?PaintRadius.Pair = null,
    border_bottom_right_radius: ?PaintRadius.Pair = null,
    border_bottom_left_radius: ?PaintRadius.Pair = null,
    background_clip: ?BackgroundClip = null,
    background_attachment: ?BackgroundAttachment = null,
    background_image: ?StaticBackground.Decl = null,
    border_image_source: ?BorderImageSource = null,
    border_image_slice: ?BorderImageSlice = null,
    background_position: ?StaticBackground.Decl = null,
    background_repeat: ?StaticBackground.Decl = null,
    background_size: ?StaticBackground.Decl = null,
    filter: ?Filter = null,
    neutral_filter: ?NativeGray.Effect = null,
    backdrop_filter: ?BackdropFilter = null,
    transform: ?Translate.Value = null,
    transform_origin: ?TransformOrigin.Value = null,
    translate: ?Translate.Value = null,
    scale: ?cssom_values.ScaleFactors = null,
    touch_action: ?TouchAction.Value = null,
    scrollbar_width: ?Scrollbar.Width = null,
    scrollbar_gutter: ?Scrollbar.Gutter = null,
    scrollbar_color: ?Scrollbar.Material = null,
    top: ?Offset = null,
    right: ?Offset = null,
    bottom: ?Offset = null,
    left: ?Offset = null,
    inset_inline_start: ?Offset = null,
    inset_inline_end: ?Offset = null,
    inset_block_start: ?Offset = null,
    inset_block_end: ?Offset = null,
    z_index: ?Stack = null,
    isolation: ?Isolation = null,
    mix_blend_mode: ?MixBlendMode = null,
    svg_shape_hint: ?SvgShapeRendering = null,
    svg_mask_type: ?SvgMaskType = null,
    svg_mask_mode: ?SvgMaskMode = null,
    content: ?GeneratedContent = null,
    // Used palette of an authored or inherited scheme; null preserves legacy defaults.
    color_scheme: ?ColorScheme.Scheme = null,
    pointer_events: ?PointerEvents = null,
    cursor: ?CursorKeyword = null,
    list_style: ?ListStyle = null,
    list_style_position: ?ListStylePosition = null,
    display: ?Display = null,
    grid_template_columns: ?Grid.List = null,
    grid_template_rows: ?Grid.List = null,
    grid_template_areas: ?Grid.Areas = null,
    grid_auto_columns: ?Grid.List = null,
    grid_auto_rows: ?Grid.List = null,
    grid_auto_flow: ?Grid.Flow = null,
    grid_column_start: ?Grid.Line = null,
    grid_column_end: ?Grid.Line = null,
    grid_row_start: ?Grid.Line = null,
    grid_row_end: ?Grid.Line = null,
    flex_direction: ?FlexDirection = null,
    flex_wrap: ?FlexWrap = null,
    justify_content: ?JustifyContent = null,
    align_items: ?AlignItems = null,
    justify_items: ?JustifyItems = null,
    align_self: ?AlignSelf = null,
    justify_self: ?AlignSelf = null,
    align_content: ?JustifyContent = null,
    flex_basis: ?FlexBasis = null,
    flex_grow: ?f64 = null,
    flex_shrink: ?f64 = null,
    overflow_x: ?Overflow = null,
    overflow_y: ?Overflow = null,
    overflow_clip_margin: ?PassiveClipMargin = null,
    order: ?i32 = null,
    // Bounded flex used gaps in CSS px (normal maps to 0 for flex).
    row_gap: ?u32 = null,
    // `normal` is zero in Flex/Grid, but 1em in multicol.
    column_gap: ?Columns.Gap = null,
    column_count: ?Columns.Count = null,
    column_width: ?Columns.Width = null,
    column_fill: ?Columns.Fill = null,
    column_span: ?Columns.Span = null,
    column_rule_width: ?u32 = null,
    column_rule_style: ?BorderStyle = null,
    column_rule_color: ?ColumnRuleColor = null,
    row_rule_width: ?u32 = null,
    row_rule_style: ?BorderStyle = null,
    row_rule_color: ?ColumnRuleColor = null,
    rule_overlap: ?GapRuleOrder = null,
    break_before: ?Columns.Break = null,
    break_after: ?Columns.Break = null,
    break_inside: ?Columns.Break = null,
    orphans: ?Columns.LineCount = null,
    widows: ?Columns.LineCount = null,

    white_space: ?WhiteSpace = null,
    overflow_wrap: ?OverflowWrap = null,
    word_break: ?WordBreak = null,
    text_wrap_style: ?TextWrapStyle = null,
    text_wrap_mode: ?TextWrapMode = null,
    text_box_trim: ?TextBoxTrim = null,
    box_decoration_break: ?BoxDecorationBreak = null,
    text_box_edge: ?TextBoxEdge = null,
    // Renderer only tracks whether a winning animation name could run.
    // Non-participating display:none boxes need no timeline or keyframe evaluation.
    animation_effect: ?AnimationEffect = null,
    animation_delay: ?AnimationDelay = null,
    animation_duration: ?AnimationDelay = null,
    animation_play: ?AnimationPlay = null,
    // Borrow the immutable declaration source rather than multiplying a
    // copied name buffer across every computed style/rule. Valid only while
    // its Program source is alive, exactly like selector/deferred slices.
    initial_animation: ?[]const u8 = null,
    text_overflow: ?TextOverflow = null,
    text_indent: ?i32 = null,
    letter_spacing: ?f64 = null,
    tab_size: ?TabSize = null,
    scroll_margin_top: ?f64 = null,
    color: ?Color = null,
    font_variant_ligatures: ?FontLigatures = null,
    font_variant_numeric: ?FontNumeric = null,
    font_synthesis_weight: ?FontSynthesis.Mode = null,
    font_synthesis_style: ?FontSynthesis.Mode = null,
    font_synthesis_small_caps: ?FontSynthesis.Mode = null,
    font_feature_settings: ?FontFeatures = null,
    font_variation_settings: ?FontVariations = null,
    font_size: ?f64 = null,
    font_weight: ?f64 = null,
    direction: ?Direction = null,
    text_align: ?TextAlign = null,
    text_align_last: ?TextAlignLast = null,
    text_transform: ?TextTransform = null,
    text_decoration_line: ?TextDecorationLine = null,
    text_underline_offset: ?UnderlineLength = null,
    text_decoration_thickness: ?UnderlineLength = null,
    text_decoration_color: ?TextDecorationColor = null,
    /// Null leaves the renderer default policy unchanged, not a font match.
    font_family: ?FontFamily.Computed = null,
    /// Null is the unauthored initial CSS normal; no used metric is implied.
    line_height: ?LineHeight.Computed = null,
    width: ?Width = null,
    min_width: ?Width = null,
    max_width: ?Width = null,
    height: ?Height = null,
    aspect_ratio: ?AspectRatio = null,
    min_height: ?Height = null,
    max_height: ?Height = null,
    background_color: ?Color = null,
    box_shadow: ?BoxShadow = null,
    outline_width: ?Outline.Length = null,
    outline_offset: ?Outline.Length = null,
    outline_style: ?Outline.Stroke = null,
    outline_color: ?ColumnRuleColor = null,
    visibility: ?Visibility = null,
    border_color: ?Color = null,
    border_width: ?u32 = null,
    borders: ?Borders = null,
    opacity: ?f64 = null,
    padding_top: ?PaddingLength = null,
    padding_right: ?PaddingLength = null,
    padding_bottom: ?PaddingLength = null,
    padding_left: ?PaddingLength = null,
    padding_inline_start: ?PaddingLength = null,
    padding_inline_end: ?PaddingLength = null,
    padding_block_start: ?PaddingLength = null,
    padding_block_end: ?PaddingLength = null,
    margin_top: ?MarginLength = null,
    margin_right: ?MarginLength = null,
    margin_bottom: ?MarginLength = null,
    margin_left: ?MarginLength = null,
    margin_inline_start: ?MarginLength = null,
    margin_inline_end: ?MarginLength = null,
    margin_block_start: ?MarginLength = null,
    margin_block_end: ?MarginLength = null,
    object_fit: ?ObjectFit = null,
    box_sizing: ?BoxSizing = null,

    pub fn authoredSynthesis(self: *const Style) ?FontSynthesis.Policy {
        if (self.font_synthesis_weight == null and self.font_synthesis_style == null and self.font_synthesis_small_caps == null)
            return null;
        return .{
            .weight = self.font_synthesis_weight orelse .auto,
            .style = self.font_synthesis_style orelse .auto,
            .small_caps = self.font_synthesis_small_caps orelse .auto,
        };
    }
    pub fn hasColumns(style: Style) bool {
        return (style.column_count orelse .auto) == .integer or (style.column_width orelse .auto) == .px;
    }

    pub fn flexGridColumnGap(style: Style) u32 {
        return switch (style.column_gap orelse .normal) {
            .normal => 0,
            .px => |px| px,
        };
    }

    pub fn paintRadii(style: Style) PaintRadius.Specified {
        return .{ style.border_top_left_radius orelse .{}, style.border_top_right_radius orelse .{}, style.border_bottom_right_radius orelse .{}, style.border_bottom_left_radius orelse .{} };
    }

    /// Resolved four physical sides are authoritative when present.
    /// A zero-width typed edge still retains its CSS style/currentColor.
    /// Geometry callers must not confuse the record with a used border.
    pub fn hasUsedBorder(style: *const Style) bool {
        if (style.borders) |borders| {
            for (borders.edges) |edge| if (edge.width != 0) return true;
            return false;
        }
        return (style.border_width orelse 0) != 0;
    }

    pub fn hasCornerPaint(style: Style) bool {
        return !PaintRadius.squareAll(style.paintRadii()) or
            (style.background_color != null and style.background_clip != null and style.background_clip != .border_box);
    }
};

pub const Attribute = struct { name: []const u8, value: []const u8 = "" };
pub const max_element_attributes = 24;
pub const max_attribute_value = 256;
pub const max_ancestors = 64;
pub const max_selector_parts = 8;
pub const max_selector_list = 16;
/// Exact, immutable linked captures use the same grammar and matching
/// budget, but may need longer syntactically valid author lists.
pub const max_certified_capture_selector_list = 32;
pub const max_program_selectors = 64;
pub const max_program_parts = 128;
const max_tests = 4;

pub const PointerEvents = enum { auto, none };
pub const CursorValue = @import("cursor_keyword.zig");
pub const CursorKeyword = CursorValue.Keyword;
/// The explicitly marker-free shorthand only.
pub const ListStyle = enum { none, disc, circle, decimal, square };
pub const ListStylePosition = enum { outside, inside };

pub const FormRequirement = enum { required, optional, not_applicable };

pub const Element = struct {
    // Private source-binder diagnostic, never inferred by selector matching.
    inspect_archive_local_translation: bool = false,
    inspect_archive_sparse_ring: bool = false,
    inspect_owned_identity_context: bool = false,
    inspect_owned_planar_affine: bool = false,
    inspect_ordinary_inline_math: bool = false,
    inspect_owned_contained_paint_geometry: bool = false,
    inspect_owned_ordered_filter: bool = false,

    tag: []const u8,
    /// Capture-owned node identity, not selector matching state.
    background_consumer: ?u16 = null,
    /// Only the ordinary authenticated owner loop may pass a pending
    /// generated background to the shared final geometry census.
    inspect_pending_generated_background: bool = false,
    xml_names: bool = false,
    /// HTML's enumerated dir value folding requires a known HTML namespace
    /// in an HTML document, not merely an ASCII-insensitive element name.
    html_dir_values: enum { unknown, folded, exact } = .unknown,
    /// Namespace and first decoded attribute value must both be witnessed.
    /// Unknown projections cannot assume that an exact byte match is a
    /// genuine match or that an ASCII-case mismatch is non-matching.
    html_type_values: enum { unknown, folded, exact } = .unknown,
    id: ?[]const u8 = null,
    classes: []const []const u8 = &.{},
    attributes: []const Attribute = &.{},
    root: bool = false,
    disabled: bool = false,
    enabled: bool = false,
    checked: bool = false,
    checked_unproved: bool = false,
    // null means no authority over the current form value.
    placeholder_shown: ?bool = null,
    form_requirement: ?FormRequirement = null,
    /// Non-HTML or unproved link-capable elements remain null.
    history_free_hyperlink: ?bool = null,
    focus: ?bool = null,
    focus_within: ?bool = null,
    fragment_target: ?bool = null,
    first_child: bool = false,
    last_child: bool = false,
    previous_element: ?*const Element = null,
    next_element: ?*const Element = null,
    first_element_child: ?*const Element = null,
    has_text_child: bool = false,
    relational_tree_complete: bool = false,
    // The fixed authenticated capture profile may carry larger authored data.
    // This does not enlarge identifier syntax or accept an unsupported selector.
    archive_attribute_budget: bool = false,
    // Only an immutable, authenticated capture can opt into these scoped
    // exceptions. Standard DOM and ordinary archive admission are unchanged.
    react_archive_metadata: bool = false,
    broad_class_inventory: bool = false,
    react_archive_svg_path: bool = false,
    // Only set after a scoped static candidate roster is validated.
    authenticated_responsive_img: bool = false,
    authenticated_picture_source: bool = false,
    pub fn validate(e: Element) error{ElementLimit}!void {
        const max_classes = elementClassLimit(e.archive_attribute_budget, e.react_archive_metadata, e.broad_class_inventory);
        const class_bytes: usize = if (e.archive_attribute_budget) max_archive_class_bytes else max_ident_bytes;
        const attr_bytes: usize = if (e.archive_attribute_budget) max_archive_attribute_value else max_attribute_value;
        if (e.tag.len > max_ident_bytes or
            (e.id != null and e.id.?.len > max_ident_bytes) or
            e.classes.len > max_classes or e.attributes.len > max_element_attributes)
            return error.ElementLimit;
        for (e.classes) |class| if (class.len > class_bytes) return error.ElementLimit;
        for (e.attributes) |attribute| {
            const svg_d = e.archive_attribute_budget and e.react_archive_metadata and e.react_archive_svg_path and
                std.mem.eql(u8, e.tag, "path") and std.mem.eql(u8, attribute.name, "d");
            const responsive_metadata = ((e.authenticated_responsive_img and std.mem.eql(u8, e.tag, "img")) or
                (e.authenticated_picture_source and std.mem.eql(u8, e.tag, "source"))) and std.mem.eql(u8, attribute.name, "srcset");
            const cap = if (svg_d) max_react_archive_svg_d else if (responsive_metadata) 2048 else attr_bytes;
            if (attribute.name.len > max_ident_bytes or attribute.value.len > cap) return error.ElementLimit;
        }
    }

    fn nameEqual(e: Element, a: []const u8, b: []const u8) bool {
        return if (e.xml_names) std.mem.eql(u8, a, b) else std.ascii.eqlIgnoreCase(a, b);
    }

    fn attr(e: Element, name: []const u8) ?[]const u8 {
        if (e.nameEqual(name, "id")) if (e.id) |id| return id;
        for (e.attributes) |attribute| {
            if (e.nameEqual(name, attribute.name)) return attribute.value;
        }
        return null;
    }
};

const Pseudo = enum { root, archive_document_unmatched_host, proof_hover, proof_focus_visible, proof_active, empty, disabled, enabled, checked, placeholder_shown, required, optional, focus, focus_within, fragment_target, first_child, last_child, only_child, first_of_type, last_of_type, only_of_type, history_free_visited, history_free_link };
const Nth = struct {
    a: i32,
    b: i32,
    kind: enum { child, last_child, of_type, last_of_type },

    filter: ?FunctionalArgs = null,

    fn matches(n: Nth, e: Element, parents: []const Element, fuel: *usize) ParseError!bool {
        if (n.filter) |filter| {
            if (!try functionalMatches(filter, e, parents, fuel)) return false;
        }
        var index: i32 = 1;
        const backwards = n.kind == .last_child or n.kind == .last_of_type;
        const of_type = n.kind == .of_type or n.kind == .last_of_type;
        var sibling = if (backwards) e.next_element else e.previous_element;
        while (sibling) |node| {
            try selectorStep(fuel);
            if (n.filter) |filter| {
                if (try functionalMatches(filter, node.*, parents, fuel)) index += 1;
            } else if (!of_type or e.nameEqual(e.tag, node.tag)) index += 1;
            sibling = if (backwards) node.next_element else node.previous_element;
        }
        if (n.a == 0) return index == n.b;
        const delta = index - n.b;
        return @rem(delta, n.a) == 0 and @divTrunc(delta, n.a) >= 0;
    }
};
fn sameTypeSibling(e: Element, backwards: bool) bool {
    var next = if (backwards) e.next_element else e.previous_element;
    while (next) |n| {
        if (e.nameEqual(e.tag, n.tag)) return true;
        next = if (backwards) n.next_element else n.previous_element;
    }
    return false;
}

const AttrOperator = enum { present, exact, includes, dash, prefix, suffix, substring };
const AttrTest = struct {
    name: []const u8,
    operator: AttrOperator = .present,
    value: []const u8 = "",
    nocase: bool = false,
    case_explicit: bool = false,
    native_input_type: bool = false,

    fn eq(t: AttrTest, a: []const u8, b: []const u8) bool {
        return if (t.nocase) std.ascii.eqlIgnoreCase(a, b) else std.mem.eql(u8, a, b);
    }

    fn matches(t: AttrTest, e: Element) ParseError!bool {
        const value = e.attr(t.name) orelse return false;
        const want = t.value;
        return switch (t.operator) {
            .present => true,
            .exact => result: {
                if (t.native_input_type) break :result switch (e.html_type_values) {
                    .unknown => error.UnsupportedSelector,
                    .folded => if (e.xml_names) std.mem.eql(u8, value, want) else std.ascii.eqlIgnoreCase(value, want),
                    .exact => std.mem.eql(u8, value, want),
                };
                const sensitive = t.eq(value, want);
                if (sensitive or t.case_explicit or !std.ascii.eqlIgnoreCase(t.name, "dir")) break :result sensitive;
                if (!std.ascii.eqlIgnoreCase(value, want)) break :result false;
                break :result switch (if (e.xml_names) .exact else e.html_dir_values) {
                    .folded => true,
                    .exact => false,
                    .unknown => error.UnsupportedSelector,
                };
            },
            .includes => blk: {
                if (want.len == 0) break :blk false;
                var tokens = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
                while (tokens.next()) |token| if (t.eq(token, want)) break :blk true;
                break :blk false;
            },
            .dash => t.eq(value, want) or (value.len > want.len and value[want.len] == '-' and t.eq(value[0..want.len], want)),
            .prefix => want.len != 0 and value.len >= want.len and t.eq(value[0..want.len], want),
            .suffix => want.len != 0 and value.len >= want.len and t.eq(value[value.len - want.len ..], want),
            .substring => want.len != 0 and if (t.nocase)
                std.ascii.findIgnoreCase(value, want) != null
            else
                std.mem.indexOf(u8, value, want) != null,
        };
    }
};
const LogicalKind = enum { any, where, not, has };
const class_escape = @import("css_name_escape.zig");
const InputTypeCondition = enum { none, ordinary_button, legacy_native };
const ParsedScope = struct {
    escaped_classes: bool = false,
    allow_selection: bool = false,
    allow_file_selector_button: bool = false,
    allow_native_input_parts: bool = false,
    standalone_dormant_control: ?GeneratedTarget = null,
    allow_ordinary_button_type_where: bool = false,
    input_type_where: InputTypeCondition = .none,
    proof_allow_hover: bool = false,
    proof_extra_input: ?ArchivedInputState = null,
    depth: u8 = 0,
    inside_has: bool = false,
    history_free: bool = false,

    fn enter(scope: ParsedScope, is_has: bool) ParseError!ParsedScope {
        if (scope.depth == max_logical_depth) return error.SelectorLimit;
        if (is_has and scope.inside_has) return error.UnsupportedSelector;
        return .{ .depth = scope.depth + 1, .inside_has = scope.inside_has or is_has, .history_free = scope.history_free, .escaped_classes = scope.escaped_classes, .proof_allow_hover = scope.proof_allow_hover, .proof_extra_input = scope.proof_extra_input };
    }
};
const FunctionalArgs = struct {
    source: []const u8,
    rank: u32,
    relative: bool,
    scope: ParsedScope,
    forgiving: bool = false,
    authored_button_type_arm: bool = false,
};
const Logical = struct { kind: LogicalKind, args: FunctionalArgs };
const Language = @import("language_range.zig");
pub const Direction = enum { ltr, rtl };
const Qualifier = union(enum) { attr: AttrTest, not_attr: AttrTest, pseudo: Pseudo, nth: Nth, logical: Logical, lang: Language.List, dir: Direction };

fn localLanguage(element: Element) ?[]const u8 {
    if (element.xml_names) {
        if (element.attr("xml:lang")) |lang| return lang;
    }
    return element.attr("lang");
}

fn contentLanguage(element: Element, parents: []const Element) []const u8 {
    if (localLanguage(element)) |language| return language;
    for (parents) |parent| if (localLanguage(parent)) |language| return language;
    return "";
}

fn localDirection(element: Element) ParseError!?Direction {
    if (element.attr("dir")) |value| {
        if (std.ascii.eqlIgnoreCase(value, "ltr")) return .ltr;
        if (std.ascii.eqlIgnoreCase(value, "rtl")) return .rtl;
        if (std.ascii.eqlIgnoreCase(value, "auto")) return error.UnsupportedSelector;
    }
    if (element.nameEqual(element.tag, "bdi")) return error.UnsupportedSelector;
    return null;
}

fn contentDirection(element: Element, parents: []const Element) ParseError!Direction {
    if (try localDirection(element)) |direction| return direction;
    for (parents) |parent| if (try localDirection(parent)) |direction| return direction;
    return .ltr;
}
const Relation = enum { start, child, descendant, adjacent, sibling };

const Compound = struct {
    previous: Relation,
    tag: ?[]const u8 = null,
    id: ?[]const u8 = null,
    classes: [max_selector_classes][]const u8 = undefined,
    class_count: usize = 0,
    tests: [max_tests]Qualifier = undefined,
    tests_count: usize = 0,

    fn rank(self: Compound) u32 {
        var result = (@as(u32, @intFromBool(self.id != null)) << 16) +
            (@as(u32, @intCast(self.class_count)) << 8) +
            @as(u32, @intFromBool(self.tag != null));
        for (self.tests[0..self.tests_count]) |term| {
            result += switch (term) {
                .logical => |l| if (l.kind == .where) 0 else l.args.rank,
                .nth => |n| 256 + if (n.filter) |filter| filter.rank else @as(u32, 0),
                else => 256,
            };
        }
        return result;
    }

    fn matches(self: Compound, element: Element, parents: []const Element, fuel: *usize) ParseError!bool {
        try selectorStep(fuel);
        if (self.tag) |tag| if (!element.nameEqual(tag, element.tag)) return false;
        if (self.id) |id| {
            const actual = element.id orelse return false;
            if (!std.mem.eql(u8, id, actual)) return false;
        }
        for (self.classes[0..self.class_count]) |class| {
            for (element.classes) |actual| {
                if (class_escape.eql(class, actual)) break;
            } else return false;
        }
        for (self.tests[0..self.tests_count]) |test_| {
            if (!switch (test_) {
                .attr => |a| try a.matches(element),
                .not_attr => |a| !try a.matches(element),
                .pseudo => |p| switch (p) {
                    .root => element.root,
                    .archive_document_unmatched_host => false,
                    .proof_hover, .proof_focus_visible, .proof_active => return error.UnsupportedSelector,
                    // The history-free capture has no provider to consult.
                    .history_free_visited => false,
                    .history_free_link => if (element.nameEqual(element.tag, "a") or element.nameEqual(element.tag, "area"))
                        element.history_free_hyperlink orelse return error.UnsupportedSelector
                    else
                        false,
                    .empty => if (element.relational_tree_complete) !element.has_text_child and element.first_element_child == null else return error.UnsupportedSelector,
                    .enabled => element.enabled,
                    .disabled => element.disabled,
                    .checked => if (element.checked_unproved) return error.UnsupportedSelector else element.checked,
                    .placeholder_shown => if (!element.nameEqual(element.tag, "input") and !element.nameEqual(element.tag, "textarea"))
                        false
                    else
                        (element.placeholder_shown orelse return error.UnsupportedSelector),
                    .required, .optional => if (!element.nameEqual(element.tag, "input") and !element.nameEqual(element.tag, "textarea") and
                        !element.nameEqual(element.tag, "select") and !element.nameEqual(element.tag, "button"))
                        false
                    else
                        ((element.form_requirement orelse return error.UnsupportedSelector) == (if (p == .required) FormRequirement.required else FormRequirement.optional)),
                    .focus => element.focus orelse return error.UnsupportedSelector,
                    .focus_within => element.focus_within orelse return error.UnsupportedSelector,
                    .fragment_target => element.fragment_target orelse return error.UnsupportedSelector,
                    .first_child => element.first_child,
                    .last_child => element.last_child,
                    .only_child => element.first_child and element.last_child,
                    .first_of_type => !sameTypeSibling(element, false),
                    .last_of_type => !sameTypeSibling(element, true),
                    .only_of_type => !sameTypeSibling(element, false) and !sameTypeSibling(element, true),
                },
                .nth => |nth| try nth.matches(element, parents, fuel),
                .lang => |lang| lang.matches(contentLanguage(element, parents)),
                .dir => |dir| dir == try contentDirection(element, parents),
                .logical => |l| (l.kind != .not) == try functionalMatches(l.args, element, parents, fuel),
            }) return false;
        }
        return true;
    }
};

const Span = struct { start: usize, end: usize };
const Selector = struct { parts: Span, rank: u32, generated: ?GeneratedTarget };
const Importance = struct {
    order: u32 = 0,
    edge_sequence: u32 = 0,
    present: bool = false,

    fn outranks(candidate: Importance, prior: Importance) bool {
        return candidate.order >= prior.order;
    }
};
const important_bit = @as(u32, 1) << 31;
const inline_bit = @as(u32, 1) << 30;
const layer_shift = 24;
const specificity_bound = @as(u32, 1) << layer_shift;

/// Author-layer rank occupies bits above full selector specificity and
/// below inline precedence. Earlier named/anonymous ranks reverse under
/// !important; unlayered goes last normally and first under !important.
fn declarationOrder(rank: u32, layer: ?u5, layer_aware: bool, important: bool) u32 {
    const priority = if (important) important_bit else @as(u32, 0);
    if (!layer_aware or rank == inline_bit) return rank | priority;
    const ordinal: u32 = if (important)
        (if (layer) |id| 31 - @as(u32, id) else 0)
    else
        (if (layer) |id| @as(u32, id) else 31);
    return rank | priority | (ordinal << layer_shift);
}

const style_fields = blk: {
    const fields = @typeInfo(Style).@"struct".field_names;
    var result: [fields.len - 1][]const u8 = undefined;
    var index: usize = 0;
    for (fields) |field| {
        if (std.mem.eql(u8, field, "borders")) continue; // computed aggregate, not a CSS property
        result[index] = field;
        index += 1;
    }
    break :blk result;
};
const field_count = style_fields.len;

// A winning background currentColor expression stays symbolic through
// explicit inheritance. Source slices are owned by the immutable revision.
const ColorPaint = struct { raw: []const u8, scheme: ColorScheme.Scheme, font_px: f64 };

/// Keep authored SDR channels; the trusted glyph painter composites this
/// alpha at paint time, not against a guessed surface.
fn translucentForeground(value: []const u8) ParseError!Color {
    const c = ColorCSSOM.paintSdrSample(value, .{}) orelse return error.UncertifiedComputedValue;
    return .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
}

fn translucentHslForeground(value: []const u8) ?Color {
    if (!std.ascii.startsWithIgnoreCase(value, "hsl(") and !std.ascii.startsWithIgnoreCase(value, "hsla(")) return null;
    const c = ColorCSSOM.paintSdrSample(value, .{}) orelse return null;
    if (c[3] == 0 or c[3] == 255) return null;
    return .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
}

fn invisibleText(value: []const u8, ctx: ColorCSSOM.Context) ?Color {
    const c = ColorCSSOM.invisibleText(value, ctx) orelse return null;
    return .{ .r = c[0], .g = c[1], .b = c[2], .a = 0 };
}

fn resolvePaintColor(paint: ColorPaint, current: Color, stock_rgba: bool) ParseError!Color {
    if (std.ascii.eqlIgnoreCase(paint.raw, "currentcolor")) return current;
    var color_buffer: [10]u8 = undefined;
    const rgba = @as(u32, current.r) << 24 | @as(u32, current.g) << 16 | @as(u32, current.b) << 8 | @as(u32, current.a);
    const text = std.fmt.bufPrint(&color_buffer, "#{x:0>8}", .{rgba}) catch unreachable;
    const ctx: ColorCSSOM.Context = .{ .current = text, .scheme = paint.scheme, .font_px = paint.font_px };
    if (ColorCSSOM.paintFunctionWithContext(paint.raw, ctx)) |c|
        return .{ .r = c[0], .g = c[1], .b = c[2] };
    if (invisibleText(paint.raw, ctx)) |invisible| return invisible;
    if (stock_rgba) {
        // Same bounded typed SDR RGBA path as the already admitted stock
        // literal foreground. Preserve channels and alpha independently;
        // do not pre-composite against an assumed backdrop. Unproved gamut,
        // missing components, and partial alpha rounding to 0/255 stay held.
        const c = ColorCSSOM.paintSdrSample(paint.raw, ctx) orelse return error.UncertifiedComputedValue;
        if (c[3] > 0 and c[3] < 255)
            return .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
    }
    return error.UncertifiedComputedValue;
}

fn resolveBackgroundPaint(paint: ColorPaint, current: ?Color) ParseError!Color {
    var color_buffer: [10]u8 = undefined;
    const text = if (current) |c| blk: {
        const rgba = @as(u32, c.r) << 24 | @as(u32, c.g) << 16 | @as(u32, c.b) << 8 | @as(u32, c.a);
        break :blk std.fmt.bufPrint(&color_buffer, "#{x:0>8}", .{rgba}) catch unreachable;
    } else null;
    const c = ColorCSSOM.paintSolidBackground(paint.raw, .{ .current = text, .scheme = paint.scheme, .font_px = paint.font_px }) orelse return error.UncertifiedComputedValue;
    return .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
}

fn backgroundOrNativeLayer(paint: ColorPaint, current: ?Color, native: ?*Program.NativePlateInk) ParseError!?Color {
    return resolveBackgroundPaint(paint, current) catch |err| {
        const plate = native orelse return err;
        if (plate.wide) |wide| {
            const ink = ColorCSSOM.resolveWideInk(paint.raw, .{ .scheme = paint.scheme, .font_px = paint.font_px }) orelse return err;
            if (ink.alpha <= 0 or ink.alpha >= 1) return err;
            wide.background = ink;
            return null;
        }
        if (!ColorCSSOM.isPaintFunction(paint.raw)) return err;
        const typed = ColorCSSOM.resolveOpaqueSdrSourceOver(paint.raw, .{ .scheme = paint.scheme, .font_px = paint.font_px }) orelse return err;
        if (typed.alpha <= 0 or typed.alpha >= 1) return err;
        plate.background = typed;
        return null;
    };
}

pub const BorderImageBands = @import("border_image_bands.zig");
pub const BorderImageSource = union(enum) { none, bands: BorderImageBands.Recipe };
pub const BorderImageSlice = union(enum) { percent100, number: u32 };
const Deferred = union(enum) { variable: []const u8, length: font.Length, line_height_minimum: f64, uniform_tile_size: []const u8, scheme: []const u8, system_color: SystemColor, paint_color: []const u8, stock_foreground: Color, inherited_paint_color: ColorPaint, line_height: []const u8, font_family: []const u8, text_style: []const u8, opacity: []const u8, font_size_expression: []const u8, font_size_revert_layer, offset_expression: []const u8, logical_edge_inherit, logical_edge_pair: struct { raw: []const u8, end: bool }, scroll_margin_expression: []const u8, spacing_expression: []const u8, ch_margin: f64, box_size_expression: []const u8, text_decoration: DecorationPending, flex_flow: []const u8, gap_shorthand: []const u8, gap_math: []const u8, outline_math: []const u8, place_content: []const u8, place_self: []const u8, columns_shorthand: []const u8, gap_rule_shorthand: []const u8, flex_shorthand: []const u8, radius_shorthand: []const u8, overflow_shorthand: []const u8, padding_shorthand: []const u8, margin_shorthand: []const u8, list_shorthand: []const u8, wrap_from_white_space: []const u8, border_image_reset: []const u8, background_reset, background_attachment_default, repeating_background: []const u8, conic_background: []const u8, width_reset };

pub const Computed = struct {
    /// A qualified owner's separately held pigment cannot be inherited
    /// implicitly from its legacy projection. Refuse explicit inheritance
    /// of an omitted color; ordinary text and box inheritance stay intact.
    wide_color_omissions: u5 = 0,
    /// Source evidence for bounded UA typography owners. A matched
    /// shorthand on this element or its ancestors is held even if another
    /// rule overrides a represented longhand; slant is not projected.
    author_font_reset_in_chain: bool = false,
    /// Winning direct literal transparent, not an inherited/default reset,
    /// var() substitution, or a color sample rounded down to 8-bit zero.
    background_color_literal_transparent: bool = false,
    background_color_paint: ?ColorPaint = null,
    font_px: f64 = font.initial_px,
    root_font_px: ?f64 = null,
    style: Style = .{},
    /// The winning author color explicitly inherits (including computed-value invalidity).
    text_color_inherits_parent: bool = false,
    /// True when this node has a winning author weight rather than UA/inheritance by absence.
    font_weight_authored: bool = false,
    /// Color, family, size and line height won on this element, not solely by
    /// inheritance. A native control can otherwise have local UA defaults.
    direct_control_text: bool = false,
    text_align_authored: bool = false,
    margin_top_authored: bool = false,
    margin_bottom_authored: bool = false,
    width_authored: bool = false,
    height_authored: bool = false,
    display_authored: bool = false,
    custom: []const vars.Property = &.{},
    custom_storage: []const u8 = &.{},
};

const edge_fields = .{
    "padding_top",          "padding_right",      "padding_bottom",      "padding_left",
    "padding_inline_start", "padding_inline_end", "padding_block_start", "padding_block_end",
    "margin_top",           "margin_right",       "margin_bottom",       "margin_left",
    "margin_inline_start",  "margin_inline_end",  "margin_block_start",  "margin_block_end",
    "top",                  "right",              "bottom",              "left",
    "inset_inline_start",   "inset_inline_end",   "inset_block_start",   "inset_block_end",
};
fn edgeSlot(comptime name: []const u8) ?usize {
    inline for (edge_fields, 0..) |field, i| if (std.mem.eql(u8, field, name)) return i;
    return null;
}

fn logicalEdge(comptime name: []const u8) bool {
    return ((edgeSlot(name) orelse 0) % 8) >= 4;
}

fn inheritedLogicalEdge(comptime field: []const u8, parent: Style) @typeInfo(@FieldType(Style, field)).optional.child {
    // Caller binds child's direction: it determines the physical property
    // being inherited, not the parent's mapping of the spelling.
    const rtl = parent.direction == .rtl;
    const group = if (comptime std.mem.startsWith(u8, field, "margin_")) "margin_" else if (comptime isOffset(field)) "" else "padding_";
    const value = if (comptime std.mem.endsWith(u8, field, "_inline_start"))
        (if (rtl) @field(parent, group ++ "right") else @field(parent, group ++ "left"))
    else if (comptime std.mem.endsWith(u8, field, "_inline_end"))
        (if (rtl) @field(parent, group ++ "left") else @field(parent, group ++ "right"))
    else if (comptime std.mem.endsWith(u8, field, "_block_start"))
        @field(parent, group ++ "top")
    else
        @field(parent, group ++ "bottom");
    return value orelse initialLogicalEdge(field);
}

fn initialLogicalEdge(comptime field: []const u8) @typeInfo(@FieldType(Style, field)).optional.child {
    if (comptime isOffset(field)) return .auto;
    return .{ .px = 0 };
}

const Declarations = struct {
    author_font_reset: bool = false,
    has_independent_scrollbar_none: bool = false,
    has_touch_action: bool = false,
    has_author_scale: bool = false,
    has_scrollbar_appearance: bool = false,
    edge_sequence: [edge_fields.len]u16 = @splat(0),
    source_declaration: u16 = 0,
    initial_transition_count: u8 = 0,
    borders: BorderCascade = .{},
    style: Style = .{},
    important: [field_count]bool = @splat(false),
    inherit: [field_count]bool = @splat(false),
    deferred: [field_count]?Deferred = @splat(null),
    declarations: [max_declarations]vars.Input = undefined,
    custom_count: usize = 0,
    compact_custom: []const vars.Input = &.{},

    fn put(self: *Declarations, comptime field: []const u8, comptime index: usize, value: anytype, important: bool) void {
        if (important or !self.important[index]) {
            @field(self.style, field) = value;
            self.important[index] = important;
            if (comptime edgeSlot(field)) |slot| self.edge_sequence[slot] = self.source_declaration;
            self.inherit[index] = false;
            self.deferred[index] = null;
        }
    }

    fn putInherit(self: *Declarations, comptime field: []const u8, comptime index: usize, important: bool) void {
        if (important or !self.important[index]) {
            @field(self.style, field) = null;
            self.important[index] = important;
            if (comptime edgeSlot(field)) |slot| self.edge_sequence[slot] = self.source_declaration;
            self.inherit[index] = true;
            self.deferred[index] = null;
        }
    }

    fn putDeferred(self: *Declarations, comptime field: []const u8, index: usize, pending_value: Deferred, important: bool) void {
        if (important or !self.important[index]) {
            @field(self.style, field) = null;
            self.important[index] = important;
            if (comptime edgeSlot(field)) |slot| self.edge_sequence[slot] = self.source_declaration;
            self.inherit[index] = false;
            self.deferred[index] = pending_value;
        }
    }

    fn apply(self: Declarations, priority: u32, source_rule: u16, layer: ?u5, layer_aware: bool, parent: Computed, out: *Style, winners: *[field_count]Importance, pending: *[field_count]?Deferred, resolver: *vars.Resolver, text_color_inherits: *bool, borders: *BorderCascade, weight_authored: *bool) ParseError!void {
        @setEvalBranchQuota(16384);
        inline for (style_fields, 0..) |field, i| {
            if (@field(self.style, field) != null or self.inherit[i] or self.deferred[i] != null) {
                const local_order = if (comptime edgeSlot(field)) |slot| self.edge_sequence[slot] else 0;
                const candidate: Importance = .{
                    .order = declarationOrder(priority, layer, layer_aware, self.important[i]),
                    .edge_sequence = (@as(u32, source_rule) << 16) | local_order,
                    .present = true,
                };
                if (candidate.outranks(winners[i])) {
                    @field(out, field) = if (self.inherit[i]) @field(parent.style, field) else @field(self.style, field);
                    winners[i] = candidate;
                    pending[i] = if (logicalEdge(field) and self.inherit[i]) .logical_edge_inherit else self.deferred[i];
                    if (comptime std.mem.eql(u8, field, "background_color")) {
                        if (self.inherit[i]) if (parent.background_color_paint) |paint| {
                            pending[i] = .{ .inherited_paint_color = paint };
                        };
                    }
                    if (comptime std.mem.eql(u8, field, "color")) text_color_inherits.* = self.inherit[i];
                    if (comptime std.mem.eql(u8, field, "font_weight")) weight_authored.* = true;
                }
            }
        }
        borders.merge(self.borders, priority, source_rule, layer, layer_aware);
        const inputs = if (self.compact_custom.len != 0) self.compact_custom else self.declarations[0..self.custom_count];
        for (inputs) |declaration| {
            try resolver.put(declaration, declarationOrder(priority, layer, layer_aware, declaration.priority == important_bit));
        }
    }
};
const Rule = struct { selectors: Span, declarations: Declarations, layer: ?u5 = null, source_offset: usize };
pub const RuleLayer = struct { offset: usize, rank: u5 };

/// Borrows selector spelling from immutable source bytes. Keep those bytes
/// alive and unchanged for the lifetime of this program and its copies.
pub const findRule = @import("rule_boundary.zig").find;
pub const declarationEnd = vars.declarationEnd;
pub const declarationImportantAt = vars.importantAt;
pub const projectCustom = @import("certified_vars.zig").projectWithStats;

pub fn checkInline(raw: []const u8) ParseError!void {
    _ = try parseDeclarations(raw);
}

pub fn checkCertifiedCaptureInline(raw: []const u8, archive: bool) ParseError!void {
    return checkLinkedCaptureInline(raw, archive, false);
}

pub fn checkLinkedCaptureInline(raw: []const u8, archive: bool, synth: bool) ParseError!void {
    return checkLinkedCaptureInlineWithVector(raw, archive, synth, false);
}
pub fn checkLinkedCaptureInlineWithVector(raw: []const u8, archive: bool, synth: bool, vector: bool) ParseError!void {
    var custom: [max_declarations]vars.Input = undefined;
    _ = try parseDeclarationsWithStorageFor(raw, if (archive) &custom else null, false, max_compact_ordinary_declarations, false, false, if (vector) .capture_vectors else if (synth) .capture_synthesis else .capture);
}

pub fn checkLinkedCaptureInlineFor(raw: []const u8, profile: SourceProfile) ParseError!void {
    if (!profile.independentShapeRendering() and !profile.independentListDisplay())
        return checkLinkedCaptureInlineWithVector(raw, profile.archiveEscapes(), profile.linkedFontSynthesis(), profile.vectorHints());
    var custom: [max_declarations]vars.Input = undefined;
    _ = try parseDeclarationsWithStorageFor(raw, &custom, false, max_compact_ordinary_declarations, false, false, independentDeclarationPolicy(profile));
}

pub fn checkRecoveredPassiveClipInline(raw: []const u8) ParseError!void {
    _ = try parseDeclarationsWithStorageFor(raw, null, false, max_compact_ordinary_declarations, false, false, .recovered_passive_clip);
}

pub fn checkIntegralSvgMaskInline(raw: []const u8) ParseError!void {
    _ = try parseDeclarationsWithStorageFor(raw, null, false, max_compact_ordinary_declarations, false, false, .integral_svg_mask);
}

pub fn checkArchiveInline(raw: []const u8) ParseError!void {
    var custom: [max_declarations]vars.Input = undefined;
    _ = try parseDeclarationsWithStorage(raw, &custom, false, max_compact_ordinary_declarations, false, false);
}

/// A stage owner provides a verdict at the compiled source ordinal for
/// this subject. Unknown is deliberately not false.
pub const RuleState = enum { eligible, ineligible, unproven };
pub const RuleIdentity = struct { ordinal: usize, source_offset: usize, layer: ?u5 };
pub const RuleFrontier = struct {
    program: *const Program,
    generation: u64,
    ctx: *const anyopaque,
    state: *const fn (*const anyopaque, RuleIdentity) RuleState,
};

const CapturedStore = struct {
    rules: []Rule,
    selectors: []Selector,
    parts: []Compound,
};
pub const max_captured_rules = 256;
pub const max_archive_captured_rules = 512;
pub const max_captured_selectors = 768;
pub const max_captured_parts = 1536;

// The immutable stock initial frame can allocate an exact shape measured
// by the certificate, but no other parser/capture profile changes budget.
const max_exact_initial_archive_rules: usize = 1536;
const max_exact_initial_archive_selectors: usize = 3072;
const max_exact_initial_archive_compounds: usize = 6144;
const max_exact_initial_archive_store_bytes: usize = 24 * 1024 * 1024;

pub const ExactArchiveCapacity = struct {
    rules: usize,
    selectors: usize,
    compounds: usize,

    fn validate(self: @This()) ParseError!void {
        if (self.rules > max_exact_initial_archive_rules) return error.RuleLimit;
        if (self.selectors > max_exact_initial_archive_selectors or self.compounds > max_exact_initial_archive_compounds)
            return error.SelectorLimit;
        if (self.rules > self.selectors or self.selectors > self.compounds) return error.InvalidSyntax;
        // Individual bounds make this arithmetic safe on all supported
        // platforms. This is a separate ceiling for the three fixed stores.
        if (self.rules * @sizeOf(Rule) + self.selectors * @sizeOf(Selector) +
            self.compounds * @sizeOf(Compound) > max_exact_initial_archive_store_bytes) return error.RuleLimit;
    }
};

/// The rendering host selects and measures the actual font for U+0030.
pub const AhemXHeight = struct {
    ctx: *const anyopaque,
    measure_64: *const fn (*const anyopaque, ?FontFamily.Computed, f64, f64) ?u32,
};

pub const FontZeroMeasure = struct {
    ctx: *const anyopaque,
    advance_64: *const fn (*const anyopaque, ?FontFamily.Computed, f64, f64) ?u32,
};

pub const PendingBackgroundSink = struct {
    ctx: *anyopaque,
    enroll: *const fn (*anyopaque, u16, []const u8) bool,
};

pub const Program = struct {
    /// Set only during one owning intake transaction; capture probes and
    /// independently compiled programs have no scope by default.
    ordinary_inline_math_store: ?*InlineMathStore = null,
    certify_values: bool = false,
    border_device_snap_1x: bool = false,
    // The certified static XHTML renderer takes its edges from CSS, not
    // the legacy symmetric solid-paint shorthand.
    css_initial_border_none: bool = false,
    generated_after_inline_margin_64: bool = false,
    stock_positive_block_margin_64: bool = false,
    responsive_image_origin: ?[]const u8 = null,
    responsive_image_viewport: u32 = 0,
    // Computed-style diagnostic only. No paint/positioning consumer is
    // authorized to lower the typed context to a translation.
    probe_identity_transform_context: bool = false,
    stock_legacy_rgba_foreground: bool = false,
    has_generated: bool = false,
    has_first_letter: bool = false,
    has_placeholder: bool = false,
    has_selection: bool = false,
    has_file_selector_button: bool = false,
    has_independent_dormant_search_decoration: bool = false,
    has_independent_dormant_temporal_reset: bool = false,
    has_independent_dormant_spin_reset: bool = false,
    native_input_required: NativeInputParts.Mask = 0,
    has_passive_intrinsic_height: bool = false,
    has_independent_fit_height: bool = false,
    has_touch_action: bool = false,
    has_independent_dormant_touch: bool = false,
    has_independent_scrollbar_none: bool = false,
    has_author_scale: bool = false,
    has_scrollbar_appearance: bool = false,
    font_viewport: ?FontViewport = null,
    font_zero: ?FontZeroMeasure = null,
    ahem_x_height: ?AhemXHeight = null,
    color_scheme_options: ColorScheme.Options = .{},
    compact_variables: bool = false,
    sparse_invalid_registration_defaults: bool = false,
    registrations: []const RegisteredProperties.Registration = &.{},
    offline_images: ?StaticBackground.OfflineImages = null,
    pending_background_sink: ?PendingBackgroundSink = null,
    initial_keyframes: ?InitialKeyframeSampler = null,
    layer_aware: bool = false,
    checked_capture_values: bool = false,
    declaration_policy: DeclarationPolicy = .legacy,
    rules: [max_rules]Rule = undefined,
    count: usize = 0,
    selectors: [max_program_selectors]Selector = undefined,
    selectors_count: usize = 0,
    parts: [max_program_parts]Compound = undefined,
    parts_count: usize = 0,
    captured: ?CapturedStore = null,

    pub fn initialTransitionDeclarations(self: *const Program) usize {
        var count: usize = 0;
        for (self.ruleView()[0..self.count]) |rule| count += rule.declarations.initial_transition_count;
        return count;
    }

    pub noinline fn hasActiveOrdinaryWordBreak(self: *const Program) bool {
        const slot = comptime fieldIndex("word_break");
        for (self.ruleView()[0..self.count]) |*rule| {
            if ((rule.declarations.style.word_break orelse .normal) != .normal or
                rule.declarations.deferred[slot] != null) return true;
        }
        return false;
    }

    /// Callers parse into undefined memory, so every field needs a value here.
    /// The rule arrays are skipped: their counts bound every read.
    fn resetToDefaults(self: *Program) void {
        const info = @typeInfo(Program).@"struct";
        inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attrs| {
            if (comptime !isRuleArray(name)) @field(self, name) = comptime attrs.defaultValue(Field).?;
        }
    }

    fn isRuleArray(name: []const u8) bool {
        for ([_][]const u8{ "rules", "selectors", "parts" }) |array| if (std.mem.eql(u8, name, array)) return true;
        return false;
    }

    fn ruleView(self: *const Program) []const Rule {
        return if (self.captured) |store| store.rules else &self.rules;
    }
    fn selectorView(self: *const Program) []const Selector {
        return if (self.captured) |store| store.selectors else &self.selectors;
    }
    fn partView(self: *const Program) []const Compound {
        return if (self.captured) |store| store.parts else &self.parts;
    }

    /// A failed replacement leaves the previous program untouched.
    pub fn replace(self: *Program, source: []const u8) ParseError!void {
        var next = try parse(source);
        next.color_scheme_options = self.color_scheme_options;
        next.font_viewport = self.font_viewport;
        next.font_zero = self.font_zero;
        next.ahem_x_height = self.ahem_x_height;
        next.css_initial_border_none = self.css_initial_border_none;
        self.* = next;
    }

    pub fn compute(self: *const Program, element: Element) (ParseError || error{ElementLimit})!Style {
        return self.computeWithContext(element, &.{}, null);
    }

    /// Ancestors are actual HTML elements, parent first. Node-state flags and
    /// normalized attributes are supplied by the document owner, never inferred.
    pub fn computeWithContext(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8) (ParseError || error{ElementLimit})!Style {
        return self.computeWithParent(element, ancestors, inline_style, .{});
    }

    pub fn computeWithParent(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Style) (ParseError || error{ElementLimit})!Style {
        var scratch: [@sizeOf(vars.Property) * vars.max_properties + @alignOf(vars.Property) + vars.max_expanded_bytes]u8 = undefined;
        var fixed: std.heap.FixedBufferAllocator = .init(&scratch);
        const result = self.computeResolved(element, ancestors, inline_style, .{ .style = parent, .font_px = parent.font_size orelse font.initial_px }, fixed.allocator()) catch |err| switch (err) {
            error.OutOfMemory => return error.VariableLimit,
            else => |e| return e,
        };
        // This allocator owns only local scratch. Never return a pointer
        // to a computed gradient allocated within this compatibility call.
        if (result.style.background_image) |image| {
            if (image.horizontal == .diagonal_computed) return error.UncertifiedComputedValue;
        }
        return result.style;
    }

    /// Return already-substituted values for inheritance. Custom values borrow
    /// from stylesheet/inline inputs or the immutable expanded buffer. The
    /// supplied allocator owns the new roster and expanded buffer.
    pub fn computeResolved(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        return self.computeResolvedWithScratch(element, ancestors, inline_style, parent, allocator, allocator);
    }

    /// Use separately reclaimable work memory for compact certified variables,
    /// rather than accumulating resolver scratch in the revision arena.
    pub fn computeResolvedWithScratch(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        return self.computeWithInlinePrepared(element, ancestors, inline_style, parent, allocator, scratch_allocator, null, false);
    }

    pub fn computeResolvedWithScratchForRender(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        return self.computeWithInlinePreparedForRender(element, ancestors, inline_style, parent, allocator, scratch_allocator, null, false);
    }

    /// Runs the ordinary cascade with transaction-local per-subject
    /// eligibility. Existing order, layers, selector rank, custom variable
    /// priority and inline declarations use the same winner logic.
    /// Generated boxes are refused until they also share this frontier.
    pub fn computeAtFrontier(self: *const Program, generation: u64, frontier: RuleFrontier, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        if (generation == 0 or frontier.generation != generation or frontier.program != self or self.has_generated)
            return error.UnprovenConditionalRule;
        return self.computeWithInlinePrepared(element, ancestors, inline_style, parent, allocator, scratch_allocator, frontier, false);
    }

    pub fn computeAtFrontierForRender(self: *const Program, generation: u64, frontier: RuleFrontier, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        if (generation == 0 or frontier.generation != generation or frontier.program != self or self.has_generated)
            return error.UnprovenConditionalRule;
        return self.computeWithInlinePreparedForRender(element, ancestors, inline_style, parent, allocator, scratch_allocator, frontier, false);
    }

    pub fn vectorHintsEnabled(self: *const Program) bool {
        return self.declaration_policy.hasVectorHints();
    }

    /// Independent SVG coverage policy, without enabling list-item,
    /// disclosure sequencing, file controls or other joint privileges.
    pub fn shapeRenderingEnabled(self: *const Program) bool {
        return self.declaration_policy.hasShapeRendering();
    }

    /// Part of source-to-used-paint admission, not a screen diagnostic.
    pub fn requiresNativeShapeRendering(self: *const Program) bool {
        return self.declaration_policy == .capture_shape_modes or self.declaration_policy == .capture_shape_list_display;
    }

    pub fn usesIndependentListDisplay(self: *const Program) bool {
        return self.declaration_policy == .capture_list_display or self.declaration_policy == .capture_shape_list_display;
    }

    pub fn ruleDeclaresIndependentFitHeight(self: *const Program, ordinal: usize) bool {
        return self.declaration_policy.independentFitHeight() and ordinal < self.count and
            isFitHeight(self.ruleView()[ordinal].declarations.style.height);
    }

    /// Non-mutating actual compiled selector match for the stock no-box
    /// preflight, not proof of the declaration winner or box existence.
    pub fn ruleMatchesPrincipal(self: *const Program, ordinal: usize, element: Element, ancestors: []const Element) ParseError!bool {
        if (ordinal >= self.count) return error.InvalidSyntax;
        const range = self.ruleView()[ordinal].selectors;
        for (self.selectorView()[range.start..range.end]) |selector| {
            if (selector.generated != null) continue;
            if (try matchesChain(self.partView()[selector.parts.start..selector.parts.end], element, ancestors)) return true;
        }
        return false;
    }

    pub fn ruleDeclaresDormantTouch(self: *const Program, ordinal: usize) bool {
        return self.has_independent_dormant_touch and ordinal < self.count and
            self.ruleView()[ordinal].declarations.has_touch_action;
    }

    pub fn ruleDeclaresIndependentScrollbarNone(self: *const Program, ordinal: usize) bool {
        return self.has_independent_scrollbar_none and ordinal < self.count and
            self.ruleView()[ordinal].declarations.has_independent_scrollbar_none;
    }

    pub fn ruleDeclaresOrdinaryListDisplay(self: *const Program, ordinal: usize) bool {
        return ordinal < self.count and self.ruleView()[ordinal].declarations.style.display == .list_item;
    }

    /// A true computed display:none suppresses the formatting box.
    /// Otherwise accept the HTML hidden UA default only with no winning
    /// author display, ordinary hidden state, and known HTML semantics.
    /// Feature guards cannot rely on the old raw [hidden] skip.
    pub fn proveIntrinsicHeightUse(self: *const Program, element: Element, result: Computed) ParseError!void {
        if (self.declaration_policy.independentFitHeight() and isFitHeight(result.style.height) and result.style.display != .none)
            return error.UnsupportedUsedIntrinsicBlockSize;
        if (result.style.display == .none or (!self.has_passive_intrinsic_height and !self.has_scrollbar_appearance and !isFitHeight(result.style.height))) return;
        if (element.attr("hidden")) |hidden| {
            if (!result.display_authored and result.style.display == null and !element.xml_names and
                element.html_dir_values == .folded and !std.ascii.eqlIgnoreCase(hidden, "until-found"))
                return;
            return error.UnprovedIntrinsicBlockSuppression;
        }
        if (isFitHeight(result.style.height)) return error.UnsupportedUsedIntrinsicBlockSize;
    }

    pub fn initialSizeContainedBlocks(self: *const Program) bool {
        return self.declaration_policy.initialSizeContainment();
    }

    pub fn ruleOwnsVectorHint(self: *const Program, ordinal: usize) bool {
        if (ordinal >= self.count) return false;
        const declarations = &self.ruleView()[ordinal].declarations;
        return declarations.style.svg_shape_hint != null or declarations.inherit[comptime fieldIndex("svg_shape_hint")];
    }

    /// A scoped SVG source consumer may resolve this one literal property
    /// without guessing an effect from an unrelated box style. Presentation
    /// hints are lower than all ordinary author declarations. The caller
    /// must settle every live container guard and provide the real parent
    /// hint (never substitute a selector's matched ancestor as the parent).
    pub fn vectorHintFor(self: *const Program, element: Element, ancestors: []const Element, inline_source: ?[]const u8, inherited: SvgShapeRendering, presentation: ?SvgShapeRendering) (ParseError || error{ElementLimit})!SvgShapeRendering {
        if (!self.shapeRenderingEnabled() or ancestors.len > max_ancestors) return error.UnsupportedValue;
        try element.validate();
        for (ancestors) |ancestor| try ancestor.validate();
        const field = comptime fieldIndex("svg_shape_hint");
        var chosen = presentation orelse inherited;
        var rank_seen: u32 = 0;
        for (self.ruleView()[0..self.count], 0..) |*rule, ordinal| {
            if (!self.ruleOwnsVectorHint(ordinal)) continue;
            var best: ?u32 = null;
            for (self.selectorView()[rule.selectors.start..rule.selectors.end]) |sel| {
                if (sel.generated != null or (best != null and best.? >= sel.rank)) continue;
                if (try matchesChain(self.partView()[sel.parts.start..sel.parts.end], element, ancestors)) best = sel.rank;
            }
            if (best) |rank| {
                const priority = declarationOrder(rank, rule.layer, self.layer_aware, rule.declarations.important[field]);
                if (priority >= rank_seen) {
                    chosen = rule.declarations.style.svg_shape_hint orelse inherited;
                    rank_seen = priority;
                }
            }
        }
        if (inline_source) |raw| {
            var scratch: [max_declarations]vars.Input = undefined;
            const policy: DeclarationPolicy = if (self.vectorHintsEnabled()) .capture_vectors else self.declaration_policy;
            const decl = try parseDeclarationsWithStorageFor(raw, &scratch, false, max_compact_ordinary_declarations, false, false, policy);
            if ((decl.style.svg_shape_hint != null or decl.inherit[field]) and declarationOrder(inline_bit, null, self.layer_aware, decl.important[field]) >= rank_seen)
                chosen = decl.style.svg_shape_hint orelse inherited;
        }
        return chosen;
    }

    /// Only the SVG style-owned consumer below is allowed to route this
    /// additional property separately. Existing unrelated raster/shape
    /// shortcuts retain the stricter prior proof.
    pub fn svgPrimitiveFillAndHintProof(self: *const Program, element: Element, ancestors: []const Element, allow_fill: bool, allow_zero_border: bool) PrimitiveFillProof {
        return self.svgPrimitiveScopedProof(element, ancestors, allow_fill, allow_zero_border, self.shapeRenderingEnabled());
    }

    /// Prove that matching author rules cannot change SVG primitive ink.
    /// The caller checks both the source and the known cloned ancestry.
    pub fn canKeepSvgPrimitivePaint(self: *const Program, element: Element, ancestors: []const Element) bool {
        return self.svgPrimitiveFillProof(element, ancestors, false) == .unchanged;
    }

    pub const PrimitiveFillProof = enum { unchanged, owned, unproven };

    /// Permit only fill declarations when separately requested by the
    /// source-backed static path client. Still run ordinary cascade to
    /// resolve the current winner, layer/inheritance and custom tokens.
    pub fn svgPrimitiveFillProof(self: *const Program, element: Element, ancestors: []const Element, allow_fill: bool) PrimitiveFillProof {
        return self.svgPrimitiveScopedProof(element, ancestors, allow_fill, allow_fill, false);
    }

    /// A CSS reset with explicitly zero literal border widths cannot draw a
    /// border on an owned SVG oval/presentation group. Keep all normal
    /// selector matching and refuse every unproved ink declaration.
    pub fn canKeepOwnedSvgOvalPaint(self: *const Program, element: Element, ancestors: []const Element) bool {
        if (!std.mem.eql(u8, element.tag, "circle") and !std.mem.eql(u8, element.tag, "ellipse") and !std.mem.eql(u8, element.tag, "g")) return false;
        return self.svgPrimitiveScopedProof(element, ancestors, false, true, false) == .unchanged;
    }

    /// A checked sole path or its passive paint group can retain
    /// source presentation ink when CSS only supplies a proved zero reset.
    /// Unlike the CSS vector-fill scope, this never projects fill/stroke.
    pub fn canKeepOwnedSvgPathOrGroupZeroReset(self: *const Program, element: Element, ancestors: []const Element) bool {
        if (!std.mem.eql(u8, element.tag, "path") and !std.mem.eql(u8, element.tag, "g")) return false;
        return self.svgPrimitiveScopedProof(element, ancestors, false, true, false) == .unchanged;
    }

    /// All source roles must retain their paint and placement; notably an
    /// unpainted source polygon is not dropped before matching selectors.
    pub fn canKeepOwnedTranslatedSvgPrimitive(self: *const Program, element: Element, ancestors: []const Element) bool {
        if (!std.mem.eql(u8, element.tag, "g") and !std.mem.eql(u8, element.tag, "path") and !std.mem.eql(u8, element.tag, "polygon")) return false;
        return self.svgPrimitiveScopedProof(element, ancestors, false, true, false) == .unchanged;
    }

    fn svgPrimitiveScopedProof(self: *const Program, element: Element, ancestors: []const Element, allow_fill: bool, allow_zero_border: bool, owns_hint: bool) PrimitiveFillProof {
        var saw_fill = false;
        for (self.ruleView()[0..self.count]) |rule| {
            var could_match = false;
            for (self.selectorView()[rule.selectors.start..rule.selectors.end]) |selector| {
                if (selector.generated != null) continue;
                if (matchesChain(self.partView()[selector.parts.start..selector.parts.end], element, ancestors) catch return .unproven) {
                    could_match = true;
                    break;
                }
            }
            if (could_match) {
                var style = rule.declarations.style;
                style.box_sizing = null;
                if (owns_hint) style.svg_shape_hint = null;
                // In the separately proved direct block-SVG path scope, an
                // absolute zero physical box reset doesn't alter SVG ink.
                // Keep every real declaration in the cascade itself.
                if (allow_fill) projectZeroSvgPrimitiveSpacing(&style);
                // Origin alone does not paint; any transform still fails
                // the primitive proof and presentation-attribute guards.
                style.transform_origin = null;
                if (style.overflow_x != null and style.overflow_x != .visible and style.overflow_x != .hidden) return .unproven;
                if (style.overflow_y != null and style.overflow_y != .visible and style.overflow_y != .hidden) return .unproven;
                style.overflow_x = null;
                style.overflow_y = null;
                if (allow_fill and style.fill != null) {
                    saw_fill = true;
                    style.fill = null;
                }
                const zero_border = allow_zero_border and rule.declarations.borders.active and provedZeroSvgPrimitiveBorders(rule.declarations.borders);
                if (!std.meta.eql(style, Style{}) or (rule.declarations.borders.active and !zero_border)) return .unproven;
                for (rule.declarations.deferred, rule.declarations.inherit, 0..) |deferred, inherit, index| {
                    if (allow_fill and index == (comptime fieldIndex("fill")) and (deferred != null or inherit)) {
                        saw_fill = true;
                        continue;
                    }
                    if (owns_hint and index == (comptime fieldIndex("svg_shape_hint")) and deferred == null) continue;
                    if (zero_border and !inherit and deferred != null and deferred.? == .border_image_reset) continue;
                    if (deferred != null or inherit) return .unproven;
                }
            }
        }
        return if (saw_fill) .owned else .unchanged;
    }

    pub fn ruleRetainsOrdinaryButtonTypeWhere(self: *const Program, ordinal: usize) bool {
        if (ordinal >= self.count) return false;
        const selector_range = self.ruleView()[ordinal].selectors;
        for (self.selectorView()[selector_range.start..selector_range.end]) |candidate| {
            if (candidate.generated != null) continue;
            for (self.partView()[candidate.parts.start..candidate.parts.end]) |part| {
                for (part.tests[0..part.tests_count]) |term| {
                    if (term == .logical and term.logical.args.authored_button_type_arm)
                        return true;
                }
            }
        }
        return false;
    }

    fn bareGeneratedTarget(self: *const Program, ordinal: usize) ?GeneratedTarget {
        if (ordinal >= self.count) return null;
        const rule = self.ruleView()[ordinal];
        if (rule.selectors.end - rule.selectors.start != 1) return null;
        return self.selectorView()[rule.selectors.start].generated;
    }

    pub fn dormantTemporalResetTarget(self: *const Program, ordinal: usize) ?NativeInputParts.TemporalReset {
        if (!self.has_independent_dormant_temporal_reset) return null;
        return NativeInputParts.TemporalReset.fromTarget(self.bareGeneratedTarget(ordinal) orelse return null);
    }

    pub fn dormantSpinResetTarget(self: *const Program, ordinal: usize) ?NativeInputParts.SpinReset {
        if (!self.has_independent_dormant_spin_reset) return null;
        return NativeInputParts.SpinReset.fromTarget(self.bareGeneratedTarget(ordinal) orelse return null);
    }

    pub fn ruleIdentityAt(self: *const Program, offset: usize) ?RuleIdentity {
        for (self.ruleView()[0..self.count], 0..) |rule, ordinal|
            if (rule.source_offset == offset)
                return .{ .ordinal = ordinal, .source_offset = offset, .layer = rule.layer };
        return null;
    }

    pub fn matchesFirstLetter(self: *const Program, element: Element, ancestors: []const Element) ParseError!bool {
        if (!self.has_first_letter) return false;
        for (self.selectorView()[0..self.selectors_count]) |selector| {
            if (selector.generated == .first_letter and
                try matchesChain(self.partView()[selector.parts.start..selector.parts.end], element, ancestors))
                return true;
        }
        return false;
    }

    pub fn matchesPlaceholder(self: *const Program, element: Element, ancestors: []const Element) ParseError!bool {
        if (!self.has_placeholder) return false;
        for (self.selectorView()[0..self.selectors_count]) |selector| {
            if (selector.generated == .placeholder and
                try matchesChain(self.partView()[selector.parts.start..selector.parts.end], element, ancestors))
                return true;
        }
        return false;
    }

    /// Compute only rules targeting this originating element's generated box.
    /// The owner supplies the origin's computed style as its pseudo parent;
    /// selector ancestors are the actual origin's ancestors.
    pub fn computeGeneratedWithScratch(self: *const Program, target: GeneratedTarget, element: Element, ancestors: []const Element, origin: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        // Highlight painting needs both the ordinary and highlight-inheritance
        // lineages, not the originating element's single generated parent.
        if (target == .archive_inactive_backdrop or target == .selection or NativeInputParts.required(target) != 0) return error.UnsupportedSelector;
        return self.computeTargetWithScratch(target, element, ancestors, null, origin, allocator, scratch_allocator, null, false, .ordinary, null);
    }

    pub const NativeInkScope = enum { ordinary, svg_path, svg_viewport, absolute_plate, wide_block, explicit_wide_foreground };
    /// A transaction-local carrier for the admitted absolute, childless
    /// paint plate. Never inflate ordinary border drafts or styles with it.
    pub const NativePlateInk = struct {
        background: ?ColorCSSOM.OpaqueSdrSourceOver = null,
        borders: [4]?ColorCSSOM.OpaqueSdrSourceOver = @splat(null),
        wide: ?*WideBlockInk = null,
        foreground_only: ?*?ColorCSSOM.WideInk = null,
        exact_clear_background: ?*bool = null,
    };

    fn exactTransparentHex(raw: []const u8) bool {
        if ((raw.len != 5 and raw.len != 9) or raw[0] != '#' or raw[raw.len - 1] != '0' or
            (raw.len == 9 and raw[7] != '0')) return false;
        for (raw[1..]) |digit| if (!std.ascii.isHex(digit)) return false;
        return true;
    }

    pub const WideBlockInk = struct {
        background: ?ColorCSSOM.WideInk = null,
        borders: [4]?ColorCSSOM.WideInk = @splat(null),
    };

    pub const QualifiedWideBlock = struct {
        /// Geometry only: legacy slots can be empty solely when the
        /// corresponding color is present in ink, never a paint fallback.
        geometry: Computed,
        ink: WideBlockInk,
    };

    /// Explicit optical qualification for the closed native wide block
    /// consumer. The ordinary style API remains held; this result cannot
    /// be passed to ordinary paint. Explicit child inheritance of any
    /// omitted pigment is rejected until that child has a typed consumer.
    /// Resolve all original selectors and declarations with normal order.
    pub fn computeWideBlock(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, inherited: Computed, allocator: std.mem.Allocator, scratch: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!QualifiedWideBlock {
        if (element.root or inline_style != null or !element.nameEqual(element.tag, "span")) return error.UnsupportedValue;
        var palette: WideBlockInk = .{};
        var bridge: NativePlateInk = .{ .wide = &palette };
        var geometry = try self.computeTargetWithScratch(null, element, ancestors, null, inherited, allocator, scratch, null, false, .wide_block, &bridge);
        if (geometry.style.display != .block or (geometry.style.position orelse .static) != .static or
            (geometry.style.opacity orelse 1) != 1 or geometry.style.background_image != null or
            geometry.style.background_color != null or palette.background == null)
            return error.UnsupportedValue;
        const edges = geometry.style.borders orelse return error.UnsupportedValue;
        var seen = false;
        geometry.wide_color_omissions = 16;
        for (edges.edges, palette.borders, 0..) |edge, typed, i| {
            // Even a border:none edge's computed color can be inherited.
            if (typed != null) geometry.wide_color_omissions |= @as(u5, 1) << @as(u3, @intCast(i));
            if (edge.width == 0 or edge.style == .none or edge.style == .hidden) continue;
            if (edge.style != .solid or typed == null or typed.?.alpha != 1 or edge.color != .transparent) {
                return error.UnsupportedValue;
            }
            seen = true;
        }
        if (!seen) return error.UnsupportedValue;
        return .{ .geometry = geometry, .ink = palette };
    }

    /// Intake consumes this result only as a certified direct passive
    /// SVG viewport or a dedicated ordered native plate. Nothing travels
    /// through normal DOM/CSSOM computed style using this function.
    pub fn computeNativeChild(self: *const Program, scope: NativeInkScope, element: Element, ancestors: []const Element, inherited: Computed, allocator: std.mem.Allocator, scratch: std.mem.Allocator, plate: ?*NativePlateInk) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        if ((scope == .absolute_plate) != (plate != null)) return error.UnsupportedValue;
        if (plate) |ink| ink.* = .{};
        const expected = switch (scope) {
            .svg_viewport => "svg",
            .absolute_plate => "span",
            else => return error.UnsupportedValue,
        };
        if (!std.mem.eql(u8, element.tag, expected)) return error.UnsupportedValue;
        return self.computeTargetWithScratch(null, element, ancestors, null, inherited, allocator, scratch, null, false, scope, plate);
    }

    pub fn computeDirectSvgVectorFill(self: *const Program, element: Element, ancestors: []const Element, inherited: Computed, allocator: std.mem.Allocator, scratch: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        if (!std.mem.eql(u8, element.tag, "path")) return error.UnsupportedValue;
        return self.computeTargetWithScratch(null, element, ancestors, null, inherited, allocator, scratch, null, false, .svg_path, null);
    }

    /// Resolve only the winning display value with the same selector,
    /// custom-variable and layer priority as a full computed style. No
    /// caller may use this to infer a visible element or change topology.
    pub fn computeDisplayOnly(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, scratch: std.mem.Allocator) !?Display {
        return (try self.computeWithInlinePrepared(element, ancestors, inline_style, parent, scratch, scratch, null, true)).style.display;
    }

    pub fn computeDisplayOnlyForRender(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, scratch: std.mem.Allocator) !?Display {
        return (try self.computeWithInlinePreparedForRender(element, ancestors, inline_style, parent, scratch, scratch, null, true)).style.display;
    }

    const InlineDeclarationScratch = struct {
        declarations: Declarations,
        compact_custom: [max_declarations]vars.Input,
    };

    pub const QualifiedSourceForeground = struct {
        geometry: Computed,
        foreground: ColorCSSOM.WideInk,
        no_background_ink: bool,
    };

    /// A paint owner may observe the actual explicit deferred foreground on
    /// an already source-qualified control or token. The conventional color
    /// is absent, not a quantized fallback; the caller cannot send the
    /// geometry to ordinary CSS paint as if it still owned a foreground.
    pub fn computeExplicitWideForeground(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch: std.mem.Allocator) (ParseError || error{ ElementLimit, OutOfMemory })!QualifiedSourceForeground {
        if (element.root or !(element.nameEqual(element.tag, "span") or element.nameEqual(element.tag, "button")))
            return error.UnsupportedValue;
        var foreground: ?ColorCSSOM.WideInk = null;
        var authored_clear = false;
        var bridge: NativePlateInk = .{ .foreground_only = &foreground, .exact_clear_background = &authored_clear };
        const actual = try self.computeInlineQualified(element, ancestors, inline_style, parent, allocator, scratch, null, false, .explicit_wide_foreground, &bridge);
        if (actual.style.color != null or actual.text_color_inherits_parent)
            return error.UnsupportedValue;
        return .{ .geometry = actual, .foreground = foreground orelse return error.UnsupportedValue, .no_background_ink = actual.style.background_color == null or authored_clear };
    }

    // Only native render entry points supply independently reclaimable work
    // storage; legacy fixed-buffer callers keep their exact storage budget.
    noinline fn computeWithInlinePreparedForRender(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator, frontier: ?RuleFrontier, only_display: bool) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        if (inline_style) |raw| {
            if (ancestors.len > max_ancestors) return error.ElementLimit;
            try element.validate();
            for (ancestors) |ancestor| try ancestor.validate();
            if (raw.len > max_source) return error.SourceLimit;
            const work = try scratch_allocator.create(InlineDeclarationScratch);
            defer scratch_allocator.destroy(work);
            const compact: ?[]vars.Input = if (element.archive_attribute_budget) &work.compact_custom else null;
            try parseDeclarationsIntoFor(&work.declarations, raw, compact, false, max_compact_ordinary_declarations, false, false, self.declaration_policy.forInline(), false, .{});
            // Inline values need the same generation-scoped frame consumer;
            // they cannot individually introduce a feature outside that scope.
            if (work.declarations.has_scrollbar_appearance and !self.has_scrollbar_appearance)
                return error.UnsupportedProperty;
            const resolved = try self.computeTargetWithScratch(null, element, ancestors, &work.declarations, parent, allocator, scratch_allocator, frontier, only_display, .ordinary, null);
            if (!only_display) try self.proveIntrinsicHeightUse(element, resolved);
            return resolved;
        }
        const resolved = try self.computeTargetWithScratch(null, element, ancestors, null, parent, allocator, scratch_allocator, frontier, only_display, .ordinary, null);
        if (!only_display) try self.proveIntrinsicHeightUse(element, resolved);
        return resolved;
    }

    noinline fn computeInlineQualified(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator, frontier: ?RuleFrontier, only_display: bool, scope: NativeInkScope, bridge: ?*NativePlateInk) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        if (inline_style) |raw| {
            if (ancestors.len > max_ancestors) return error.ElementLimit;
            try element.validate();
            for (ancestors) |ancestor| try ancestor.validate();
            if (raw.len > max_source) return error.SourceLimit;
            const work = try scratch_allocator.create(InlineDeclarationScratch);
            defer scratch_allocator.destroy(work);
            const compact: ?[]vars.Input = if (element.archive_attribute_budget) &work.compact_custom else null;
            try parseDeclarationsIntoFor(&work.declarations, raw, compact, false, max_compact_ordinary_declarations, false, false, self.declaration_policy.forInline(), scope == .explicit_wide_foreground, .{});
            // Inline values need the same generation-scoped frame consumer;
            // they cannot individually introduce a feature outside that scope.
            if (work.declarations.has_scrollbar_appearance and !self.has_scrollbar_appearance)
                return error.UnsupportedProperty;
            const resolved = try self.computeTargetWithScratch(null, element, ancestors, &work.declarations, parent, allocator, scratch_allocator, frontier, only_display, scope, bridge);
            if (!only_display) try self.proveIntrinsicHeightUse(element, resolved);
            return resolved;
        }
        const resolved = try self.computeTargetWithScratch(null, element, ancestors, null, parent, allocator, scratch_allocator, frontier, only_display, scope, bridge);
        if (!only_display) try self.proveIntrinsicHeightUse(element, resolved);
        return resolved;
    }

    // Prepare inline declarations before entering the heavy computation
    // frame. Parser scratch and cascade scratch do not need to be live on
    // the stack together, but the borrowed declarations span both steps.
    noinline fn computeWithInlinePrepared(self: *const Program, element: Element, ancestors: []const Element, inline_style: ?[]const u8, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator, frontier: ?RuleFrontier, only_display: bool) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        if (inline_style) |raw| {
            if (ancestors.len > max_ancestors) return error.ElementLimit;
            try element.validate();
            for (ancestors) |ancestor| try ancestor.validate();
            if (raw.len > max_source) return error.SourceLimit;
            var fixed_custom: [max_declarations]vars.Input = undefined;
            const declarations = if (self.declaration_policy.forInline() != .legacy)
                try parseDeclarationsWithStorageFor(raw, if (element.archive_attribute_budget) &fixed_custom else null, false, max_compact_ordinary_declarations, false, false, self.declaration_policy.forInline())
            else if (element.archive_attribute_budget)
                try parseDeclarationsWithStorage(raw, &fixed_custom, false, max_compact_ordinary_declarations, false, false)
            else
                try parseDeclarations(raw);
            return self.computeTargetWithScratch(null, element, ancestors, &declarations, parent, allocator, scratch_allocator, frontier, only_display, .ordinary, null);
        }
        return self.computeTargetWithScratch(null, element, ancestors, null, parent, allocator, scratch_allocator, frontier, only_display, .ordinary, null);
    }

    fn computeTargetWithScratch(self: *const Program, target: ?GeneratedTarget, element: Element, ancestors: []const Element, inline_declarations: ?*const Declarations, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator, frontier: ?RuleFrontier, only_display: bool, native_ink: NativeInkScope, native_plate: ?*NativePlateInk) (ParseError || error{ ElementLimit, OutOfMemory })!Computed {
        var result: Computed = undefined;
        try self.computeTargetInto(target, element, ancestors, inline_declarations, parent, allocator, scratch_allocator, frontier, only_display, native_ink, native_plate, &result);
        return result;
    }

    // The cascade has many independent, fallible property resolutions.
    // Keep their small error unions off the stack instead of materializing
    // a full Computed-sized error union on every failing branch.
    noinline fn computeTargetInto(self: *const Program, target: ?GeneratedTarget, element: Element, ancestors: []const Element, inline_declarations: ?*const Declarations, parent: Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator, frontier: ?RuleFrontier, only_display: bool, native_ink: NativeInkScope, native_plate: ?*NativePlateInk, result: *Computed) (ParseError || error{ ElementLimit, OutOfMemory })!void {
        if (ancestors.len > max_ancestors) return error.ElementLimit;
        try element.validate();
        for (ancestors) |ancestor| try ancestor.validate();
        var out: Style = .{ .fill = parent.style.fill, .stroke = parent.style.stroke, .stroke_width = parent.style.stroke_width, .text_transform = parent.style.text_transform, .pointer_events = parent.style.pointer_events, .cursor = parent.style.cursor, .scrollbar_color = parent.style.scrollbar_color, .list_style = parent.style.list_style, .list_style_position = parent.style.list_style_position, .visibility = parent.style.visibility };
        if (self.declaration_policy == .integral_svg_mask and target == null and element.nameEqual(element.tag, "mask")) {
            for (element.attributes) |attr| if (std.mem.eql(u8, attr.name, "mask-type")) {
                out.svg_mask_type = parseLonghand("svg_mask_type", attr.value) catch null;
                break;
            };
        }
        if (target == null and element.nameEqual(element.tag, "svg")) {
            for (element.attributes) |attr| {
                if (std.mem.eql(u8, attr.name, "stroke"))
                    out.stroke = try parseLonghand("stroke", attr.value)
                else if (std.mem.eql(u8, attr.name, "stroke-width"))
                    out.stroke_width = try SvgStrokeWidth.parse(attr.value);
            }
        }
        var priorities: [field_count]Importance = @splat(.{});
        var pending: [field_count]?Deferred = @splat(null);
        var text_color_inherits = false;
        var weight_authored = false;
        var borders: BorderCascade = .{};
        var resolver = if (self.compact_variables)
            try vars.Resolver.initCompact(parent.custom, scratch_allocator)
        else
            try vars.Resolver.init(parent.custom);
        defer if (self.compact_variables) resolver.deinitCompact(scratch_allocator);
        try resolver.applyRegistrationsFor(self.registrations, self.sparse_invalid_registration_defaults);
        var local = self.registrations.len != 0;
        var author_font_reset = parent.author_font_reset_in_chain;
        for (self.ruleView()[0..self.count], 0..) |rule, ordinal| {
            var best: ?u32 = null;
            for (self.selectorView()[rule.selectors.start..rule.selectors.end]) |selector| {
                if (selector.generated != target) continue;
                if (best != null and best.? >= selector.rank) continue;
                if (try matchesChain(self.partView()[selector.parts.start..selector.parts.end], element, ancestors)) best = selector.rank;
            }
            if (best) |rank| {
                if (frontier) |gate| switch (gate.state(gate.ctx, .{ .ordinal = ordinal, .source_offset = rule.source_offset, .layer = rule.layer })) {
                    .eligible => {},
                    .ineligible => continue,
                    .unproven => return error.UnprovenConditionalRule,
                };
                try rule.declarations.apply(rank, @intCast(ordinal + 1), rule.layer, self.layer_aware, parent, &out, &priorities, &pending, &resolver, &text_color_inherits, &borders, &weight_authored);
                local = local or rule.declarations.custom_count != 0;
                author_font_reset = author_font_reset or rule.declarations.author_font_reset;
            }
        }
        const opacity_index = comptime fieldIndex("opacity");
        const stylesheet_opacity = pending[opacity_index];
        const stylesheet_opacity_value = out.opacity;
        const stylesheet_borders = borders;
        const font_index = comptime fieldIndex("font_size");
        const stylesheet_font_size = pending[font_index];
        const stylesheet_font_size_value = out.font_size;
        const font_weight_index = comptime fieldIndex("font_weight");
        const text_align_index = comptime fieldIndex("text_align");
        const stylesheet_font_weight = pending[font_weight_index];
        const stylesheet_weight_authored = weight_authored;
        const stylesheet_text_align = pending[text_align_index];
        const stylesheet_align_authored = priorities[text_align_index].present;
        const font_family_index = comptime fieldIndex("font_family");
        const inherited_font_family = parent.style.font_family;
        const stylesheet_font_family: FontFamilyWinner = .{
            .specified = pending[font_family_index],
            .value = out.font_family orelse inherited_font_family,
        };
        const line_height_index = comptime fieldIndex("line_height");
        const inherited_line_height = parent.style.line_height;
        const stylesheet_line_height: LineHeightWinner = .{
            .specified = pending[line_height_index],
            .value = out.line_height orelse inherited_line_height,
        };
        if (inline_declarations) |declarations| {
            try declarations.apply(inline_bit, std.math.maxInt(u16), null, self.layer_aware, parent, &out, &priorities, &pending, &resolver, &text_color_inherits, &borders, &weight_authored);
            local = local or declarations.custom_count != 0;
            author_font_reset = author_font_reset or declarations.author_font_reset;
        }
        if (only_display) {
            const index = comptime fieldIndex("display");
            const display = if (pending[index]) |specified| try resolveDeferred("display", specified, parent, &resolver, .{ .em = parent.font_px, .rem = parent.root_font_px orelse font.initial_px, .viewport = self.font_viewport }, self.certify_values, self.color_scheme_options, parent.style.color_scheme, null) else out.display;
            result.* = .{ .style = .{ .display = display } };
            return;
        }
        // Font size computes before every ordinary font-relative longhand.
        // Size em/% read the parent; root font-size rem reads the initial size.
        const root_base = parent.root_font_px orelse font.initial_px;
        const establishes_line_root = target == null and element.root and ancestors.len == 0 and parent.root_font_px == null;
        const root_line_lease = if (establishes_line_root or lineRootInAncestry(element, ancestors, target != null)) self.ordinary_inline_math_store else null;
        const parent_line_units: LineOwner = .{
            .basis = .{
                .local_px = if (establishes_line_root) null else LineHeight.definitePx(parent.style.line_height, parent.font_px),
                .root_px = if (!establishes_line_root) if (root_line_lease) |lease| lease.rootLinePx() else null else null,
            },
        };
        if (pending[font_index] != null and pending[font_index].? == .font_size_revert_layer) {
            const from_inline = priorities[font_index].order & inline_bit != 0;
            const prior_rolls_back = stylesheet_font_size != null and stylesheet_font_size.? == .font_size_revert_layer;
            if (from_inline and !prior_rolls_back) {
                pending[font_index] = stylesheet_font_size;
                out.font_size = stylesheet_font_size_value orelse parent.style.font_size;
            } else {
                pending[font_index] = null;
                out.font_size = parent.style.font_size;
            }
        }
        if (pending[font_index]) |specified| {
            const bases: FontBases = .{ .em = parent.font_px, .rem = root_base, .viewport = self.font_viewport, .lines = &parent_line_units };
            out.font_size = try resolveDeferred("font_size", specified, parent, &resolver, bases, self.certify_values, self.color_scheme_options, null, null);
        }
        const font_px = out.font_size orelse parent.font_px;
        const root_font_px = parent.root_font_px orelse font_px;
        // Color scheme computes first; system colors are resolved for the
        // locally selected palette and inherit as already computed RGB.
        const scheme_index = comptime fieldIndex("color_scheme");
        if (pending[scheme_index]) |specified| {
            out.color_scheme = try resolveDeferred("color_scheme", specified, parent, &resolver, .{ .em = font_px, .rem = root_font_px }, self.certify_values, self.color_scheme_options, null, null);
        } else {
            out.color_scheme = parent.style.color_scheme orelse if (self.color_scheme_options.page_supported.len != 0)
                ColorScheme.choose(&.{ .normal = true }, self.color_scheme_options).scheme
            else
                null;
        }
        const weight_from_inline = priorities[font_weight_index].order & inline_bit != 0;
        out.font_weight = try resolveTextStyle("font_weight", pending[font_weight_index], parent.style.font_weight, if (weight_from_inline) stylesheet_font_weight else null, &resolver, &weight_authored, weight_from_inline and stylesheet_weight_authored, .unknown);
        const align_from_inline = priorities[text_align_index].order & inline_bit != 0;
        var align_authored = priorities[text_align_index].present;
        const align_parent: TextStyle.Direction = if (parent.style.direction) |direction| switch (direction) {
            .ltr => .ltr,
            .rtl => .rtl,
        } else if (target == null) parentTextDirection(element, ancestors) else .unknown;
        out.text_align = try resolveTextStyle("text_align", pending[text_align_index], parent.style.text_align, if (align_from_inline) stylesheet_text_align else null, &resolver, &align_authored, align_from_inline and stylesheet_align_authored, align_parent);
        out.font_family = try resolveFontFamily(.{
            .specified = pending[font_family_index],
            .value = out.font_family orelse inherited_font_family,
        }, inherited_font_family, if (priorities[font_family_index].order & inline_bit != 0) stylesheet_font_family else null, &resolver);
        out.line_height = try resolveLineHeight(.{
            .specified = pending[line_height_index],
            .value = out.line_height orelse inherited_line_height,
        }, inherited_line_height, if (priorities[line_height_index].order & inline_bit != 0) stylesheet_line_height else null, &resolver, .{
            .element_font_px = font_px,
            .root_font_px = root_font_px,
            .line_units = &parent_line_units.basis,
        });
        const current_line_px = LineHeight.definitePx(out.line_height, font_px);
        const local_line_owner: LineOwner = .{
            .computed = out.line_height,
            .basis = .{
                .local_px = current_line_px,
                .root_px = if (establishes_line_root) current_line_px else parent_line_units.basis.root_px,
            },
        };
        if (pending[opacity_index]) |specified| {
            out.opacity = try resolveOpacity(specified, parent.style.opacity, if (priorities[opacity_index].order & inline_bit != 0) stylesheet_opacity else null, if (priorities[opacity_index].order & inline_bit != 0) stylesheet_opacity_value else null, &resolver);
        }
        const direction_index = comptime fieldIndex("direction");
        if (pending[direction_index]) |specified|
            out.direction = try resolveDeferred("direction", specified, parent, &resolver, .{ .em = font_px, .rem = root_font_px }, self.certify_values, self.color_scheme_options, out.color_scheme, null)
        else if (!priorities[direction_index].present)
            out.direction = if (target == null) (localDirection(element) catch null) orelse parent.style.direction else parent.style.direction;
        pending[direction_index] = null;
        const rtl = out.direction == .rtl;
        // Symmetric width/color longhands already enter the typed cascade.
        // On this host they also need a typed initial style even when no
        // style declaration activates the existing path. Keep that typed
        // color available to descendants while all initial edges stay empty.
        const css_border_widths = self.css_initial_border_none and target == null and (native_ink == .ordinary or native_ink == .wide_block) and
            !element.nameEqual(element.tag, "svg");
        if (borders.active or (css_border_widths and borders.hasSymmetricWidthOrColor()) or (borders.all_inherit and parent.style.borders != null)) {
            // A legacy symmetric RGB value is still the computed color
            // on each parent side even when no physical edge was created.
            // Translate only that color for typed inherit, not legacy width.
            const inherited_edges = parent.style.borders orelse if (parent.style.border_color) |color|
                @as(?Borders, .{ .edges = @splat(.{ .color = .{ .rgb = color } }) })
            else
                null;
            out.borders = try borders.compute(&stylesheet_borders, inherited_edges, @truncate(parent.wide_color_omissions), &resolver, .{ .em = font_px, .rem = root_font_px, .border_device_snap_1x = self.border_device_snap_1x }, out.color_scheme orelse self.color_scheme_options.browser_default, rtl, if (native_ink == .explicit_wide_foreground) null else native_plate, css_border_widths);
            // New consumers get one consistent edge model, not stale symmetric fallback.
            out.border_width = null;
            out.border_color = null;
        }
        const decoration_index = comptime fieldIndex("text_decoration_line");
        if (pending[decoration_index]) |specified| {
            out.text_decoration_line = try resolveDecoration(specified, parent.style.text_decoration_line, &resolver);
        }
        @setEvalBranchQuota(32768);
        var edge_parent = parent;
        edge_parent.style.direction = out.direction;
        const edge_bases: FontBases = .{ .em = font_px, .rem = root_font_px, .viewport = self.font_viewport, .ordinary_inline_math = if (element.inspect_ordinary_inline_math and target == null and native_ink == .ordinary) self.ordinary_inline_math_store else null, .retain_positive_block_margin = self.stock_positive_block_margin_64 and target == null };
        inline for (.{ "padding_", "margin_", "inset_" }) |group| {
            inline for (.{ "inline_start", "inline_end", "block_start", "block_end" }, 0..) |logical_side, i| {
                const logical = group ++ logical_side;
                const logical_index = comptime fieldIndex(logical);
                if (priorities[logical_index].present) {
                    inline for (.{ "left", "right", "top", "bottom" }, 0..) |physical_side, j| {
                        const physical = if (comptime std.mem.eql(u8, group, "inset_")) physical_side else group ++ physical_side;
                        const maps = switch (i) {
                            0 => j == @as(usize, @intFromBool(rtl)),
                            1 => j == @as(usize, @intFromBool(!rtl)),
                            2 => j == 2,
                            3 => j == 3,
                            else => unreachable,
                        };
                        if (maps) {
                            const physical_index = comptime fieldIndex(physical);
                            const logical_winner = priorities[logical_index];
                            const physical_winner = priorities[physical_index];
                            if (!physical_winner.present or logical_winner.order > physical_winner.order or
                                (logical_winner.order == physical_winner.order and logical_winner.edge_sequence > physical_winner.edge_sequence))
                            {
                                @field(out, physical) = if (pending[logical_index]) |specified|
                                    try resolveDeferred(logical, specified, edge_parent, &resolver, edge_bases, self.certify_values, self.color_scheme_options, out.color_scheme, null)
                                else
                                    @field(out, logical);
                                if (@field(out, physical) == null) @field(out, physical) = initialLogicalEdge(logical);
                                pending[physical_index] = null;
                            }
                        }
                    }
                    @field(out, logical) = null;
                    pending[logical_index] = null;
                }
            }
        }
        // Inherit transfers computed absolute values, never unresolved em/rem.
        inline for (style_fields, 0..) |field, i| {
            if (comptime !std.mem.eql(u8, field, "font_size") and !std.mem.eql(u8, field, "color_scheme") and !std.mem.eql(u8, field, "line_height") and !std.mem.eql(u8, field, "font_family") and !std.mem.eql(u8, field, "font_weight") and !std.mem.eql(u8, field, "text_align") and !std.mem.eql(u8, field, "opacity") and !std.mem.eql(u8, field, "text_decoration_line") and !std.mem.eql(u8, field, "background_color")) {
                const is_legacy_border = comptime std.mem.eql(u8, field, "border_width") or std.mem.eql(u8, field, "border_color");
                if (!is_legacy_border or out.borders == null) {
                    if (pending[i]) |specified| {
                        @field(out, field) = try resolveDeferred(field, specified, parent, &resolver, .{ .em = font_px, .rem = root_font_px, .viewport = self.font_viewport, .retain_generated_inline_margin = self.generated_after_inline_margin_64 and target == .after, .retain_positive_block_margin = self.stock_positive_block_margin_64 and target == null, .archive_local_translation = (element.inspect_archive_local_translation and target == null) or (element.inspect_owned_contained_paint_geometry and (target == .before or target == .after)), .ordinary_inline_math = if (element.inspect_ordinary_inline_math and target == null and native_ink == .ordinary) self.ordinary_inline_math_store else null, .lines = &local_line_owner, .font_zero = self.font_zero, .ahem_x_height = self.ahem_x_height, .family = out.font_family, .weight = out.font_weight orelse 400, .stock_legacy_rgba_foreground = self.stock_legacy_rgba_foreground, .foreground_only = if (comptime std.mem.eql(u8, field, "color")) if (native_ink == .explicit_wide_foreground) if (native_plate) |bridge| bridge.foreground_only else null else null else null, .direct_vector_fill = native_ink == .svg_path or native_ink == .svg_viewport, .gradient_allocator = if (comptime std.mem.eql(u8, field, "background_image")) allocator else null }, self.certify_values, self.color_scheme_options, out.color_scheme, if (comptime std.mem.eql(u8, field, "color")) &text_color_inherits else null);
                    }
                }
            }
        }
        var retained_background_paint: ?ColorPaint = null;
        var background_color_literal_transparent = false;
        const palette = out.color_scheme orelse self.color_scheme_options.browser_default;
        const background_index = comptime fieldIndex("background_color");
        if (parent.wide_color_omissions & 16 != 0 and priorities[background_index].present and
            pending[background_index] == null and out.background_color == null) return error.UncertifiedComputedValue;
        if (pending[background_index]) |specified| {
            const ink = out.color orelse parent.style.color orelse systemRgb(.canvas_text, palette);
            switch (specified) {
                .paint_color => |raw| {
                    if (std.ascii.eqlIgnoreCase(raw, "transparent") or exactTransparentHex(raw)) {
                        out.background_color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
                        background_color_literal_transparent = std.ascii.eqlIgnoreCase(raw, "transparent");
                        if (native_ink == .explicit_wide_foreground) {
                            if (native_plate) |bridge| if (bridge.exact_clear_background) |known| {
                                known.* = true;
                            };
                        }
                    } else {
                        const paint: ColorPaint = .{ .raw = raw, .scheme = palette, .font_px = font_px };
                        out.background_color = try backgroundOrNativeLayer(paint, ink, if (native_ink == .explicit_wide_foreground) null else native_plate);
                        retained_background_paint = paint;
                    }
                },
                .inherited_paint_color => |paint| {
                    if (parent.wide_color_omissions & 16 != 0) return error.UncertifiedComputedValue;
                    out.background_color = try backgroundOrNativeLayer(paint, ink, if (native_ink == .explicit_wide_foreground) null else native_plate);
                    retained_background_paint = paint;
                },
                .variable => |raw| blk: {
                    var scratch: [vars.max_tokens]u8 = undefined;
                    const expansion = (try resolver.resolve(raw, 0, &scratch)) orelse break :blk;
                    if (std.ascii.eqlIgnoreCase(expansion, "inherit")) {
                        if (parent.wide_color_omissions & 16 != 0) return error.UncertifiedComputedValue;
                        if (parent.background_color_paint) |paint| {
                            out.background_color = try backgroundOrNativeLayer(paint, ink, if (native_ink == .explicit_wide_foreground) null else native_plate);
                            retained_background_paint = paint;
                            break :blk;
                        }
                    }
                    if (ColorCSSOM.isPaintFunction(expansion) and ColorCSSOM.specified(expansion) == .valid) {
                        // The expanded buffer cannot be borrowed into descendants.
                        // Context-dependent expressions require durable parse storage.
                        out.background_color = try backgroundOrNativeLayer(.{ .raw = expansion, .scheme = palette, .font_px = font_px }, null, if (native_ink == .explicit_wide_foreground) null else native_plate);
                        break :blk;
                    }
                    out.background_color = try resolveDeferred("background_color", specified, parent, &resolver, .{ .em = font_px, .rem = root_font_px, .viewport = self.font_viewport }, self.certify_values, self.color_scheme_options, out.color_scheme, null);
                },
                else => out.background_color = try resolveDeferred("background_color", specified, parent, &resolver, .{ .em = font_px, .rem = root_font_px, .viewport = self.font_viewport }, self.certify_values, self.color_scheme_options, out.color_scheme, null),
            }
        }

        if (!priorities[comptime fieldIndex("caption_side")].present) out.caption_side = parent.style.caption_side;
        if (!priorities[comptime fieldIndex("overflow_wrap")].present) out.overflow_wrap = parent.style.overflow_wrap;
        if (!priorities[comptime fieldIndex("word_break")].present) out.word_break = parent.style.word_break;
        if (!priorities[comptime fieldIndex("font_variant_ligatures")].present)
            out.font_variant_ligatures = parent.style.font_variant_ligatures;
        if (!priorities[comptime fieldIndex("font_variant_numeric")].present)
            out.font_variant_numeric = parent.style.font_variant_numeric;
        inline for (synthesis_axes) |axis| {
            const field = axis[1];
            if (!priorities[comptime fieldIndex(field)].present)
                @field(out, field) = @field(parent.style, field);
        }
        if (!priorities[comptime fieldIndex("svg_shape_hint")].present)
            out.svg_shape_hint = parent.style.svg_shape_hint;
        if (!priorities[comptime fieldIndex("font_feature_settings")].present)
            out.font_feature_settings = parent.style.font_feature_settings;
        if (!priorities[comptime fieldIndex("font_variation_settings")].present)
            out.font_variation_settings = parent.style.font_variation_settings;
        if (!priorities[comptime fieldIndex("text_box_edge")].present) out.text_box_edge = parent.style.text_box_edge;
        if (!priorities[comptime fieldIndex("text_wrap_style")].present) out.text_wrap_style = parent.style.text_wrap_style;
        const wrap_declared = priorities[comptime fieldIndex("text_wrap_mode")].present;
        const ua_pre = target == null and std.ascii.eqlIgnoreCase(element.tag, "pre") and
            !priorities[comptime fieldIndex("white_space")].present;
        if (!wrap_declared) out.text_wrap_mode = if (ua_pre) null else parent.style.text_wrap_mode;
        if (out.text_wrap_mode) |mode| {
            const basis = out.white_space orelse (if (ua_pre) .pre else parent.style.white_space orelse .normal);
            const used = try mode.combining(basis);
            if (out.white_space != null or used != basis) out.white_space = used;
        }
        if (!priorities[comptime fieldIndex("text_indent")].present) out.text_indent = parent.style.text_indent;
        if (!priorities[comptime fieldIndex("letter_spacing")].present) out.letter_spacing = parent.style.letter_spacing;
        if (!priorities[comptime fieldIndex("tab_size")].present) out.tab_size = parent.style.tab_size;
        if (!priorities[comptime fieldIndex("text_underline_offset")].present) out.text_underline_offset = parent.style.text_underline_offset;
        if (!priorities[comptime fieldIndex("text_align_last")].present) out.text_align_last = parent.style.text_align_last;
        if (!priorities[comptime fieldIndex("orphans")].present) out.orphans = parent.style.orphans;
        if (!priorities[comptime fieldIndex("widows")].present) out.widows = parent.style.widows;
        inline for (.{ "outline_width", "outline_offset" }) |field| if (@field(out, field)) |length| {
            @field(out, field) = try length.computed(font_px, root_font_px);
        };
        inline for (corner_fields) |field| if (@field(out, field)) |pair| {
            @field(out, field) = try pair.computed(font_px, root_font_px);
        };
        if (out.box_shadow) |shadow| if (shadow == .exterior) {
            out.box_shadow = .{ .exterior = try shadow.exterior.resolve(font_px, root_font_px) };
        };
        if ((if (out.background_image) |image| image.horizontal == .observed_ramp else false) and
            (!element.inspect_owned_contained_paint_geometry or (target != .before and target != .after) or
                out.position != .absolute or out.pointer_events != .none or out.animation_effect == .possible or
                (out.filter orelse .none) != .none)) return error.UncertifiedComputedValue;
        if (out.box_shadow) |shadow| {
            if (shadow == .exterior and shadow.exterior.source_slots > 1 and !element.inspect_archive_sparse_ring)
                return error.UncertifiedComputedValue;
        }
        if ((out.box_shadow orelse .none) == .observed_clipped_exterior and
            (!element.inspect_owned_contained_paint_geometry or (target != .before and target != .after) or
                out.position != .absolute or out.opacity != 0 or out.pointer_events != .none or
                out.animation_effect == .possible or (out.filter orelse .none) != .none))
            return error.UncertifiedComputedValue;
        if ((if (out.transform) |t| t.planar_rotation_rad != null else false) and
            (!element.inspect_owned_planar_affine or target != null)) return error.UncertifiedComputedValue;
        if (!self.probe_identity_transform_context and !element.inspect_owned_identity_context and (if (out.transform) |t| t.identity_context else false))
            return error.UncertifiedComputedValue;
        if ((out.filter orelse .none) == .ordered_drop_shadow and (!element.inspect_owned_ordered_filter or target != null))
            return error.UncertifiedComputedValue;
        if (out.animation_effect == .possible and out.display != .none) animation_sample: {
            const sampler = self.initial_keyframes orelse return error.UncertifiedComputedValue;
            const item = out.initial_animation orelse return error.UncertifiedComputedValue;
            const delay = out.animation_delay orelse AnimationDelay{};
            const duration = out.animation_duration orelse AnimationDelay{};
            if (out.animation_play != .paused or item.len == 0 or delay.len != 1 or delay.seconds[0] != 0 or
                duration.len != 1 or duration.seconds[0] <= 0)
                return error.UncertifiedComputedValue;
            const sampled = sampleInitialAnimation(item, sampler) orelse return error.UncertifiedComputedValue;
            // Animation origin sorts below important declarations.
            if (priorities[comptime fieldIndex("transform")].order & important_bit != 0) break :animation_sample;
            out.transform = sampled;
        }
        if (out.transform_origin) |pivot| out.transform_origin = try pivot.compute(font_px, root_font_px);
        if (out.transform) |t| out.transform = try t.withFont(font_px, root_font_px);
        if (out.translate) |t| out.translate = try t.withFont(font_px, root_font_px);
        // CSS Overflow Level 3 editor's draft: visible becomes auto
        // next to a scrollable axis; clip stays non-scrollable.
        if (out.overflow_x != null or out.overflow_y != null) {
            const x = out.overflow_x orelse .visible;
            const y = out.overflow_y orelse .visible;
            out.overflow_x = x.computeAgainst(y);
            out.overflow_y = y.computeAgainst(x);
        }
        if (out.background_image) |*image| if (image.external_root) |path| {
            image.pending_placement = false;
            if (self.offline_images) |offline| {
                image.unavailable = offline.read(offline.ctx, path);
                if (image.unavailable == null) {
                    image.hosted_svg = if (offline.svg) |lookup| lookup(offline.ctx, path) else null;
                    image.hosted_png = if (offline.png) |lookup| lookup(offline.ctx, path) else null;
                    image.hosted_rgb8_png = if (offline.rgb8_png) |lookup| lookup(offline.ctx, path) else null;
                }
            }
            if (image.unavailable == null) {
                const available: u2 = @as(u2, @intFromBool(image.hosted_svg != null)) +
                    @as(u2, @intFromBool(image.hosted_png != null)) + @as(u2, @intFromBool(image.hosted_rgb8_png != null));
                if (available > 1) return error.UnprovedBackgroundImageRoute;
                if (available == 0) {
                    const sink = self.pending_background_sink orelse return error.UnprovedBackgroundImageRoute;
                    const consumer = element.background_consumer orelse return error.UnprovedBackgroundImageRoute;
                    if (native_ink != .ordinary or element.root or
                        std.ascii.eqlIgnoreCase(element.tag, "html") or std.ascii.eqlIgnoreCase(element.tag, "body"))
                        return error.UnprovedBackgroundImageRoute;
                    if (target) |pseudo| {
                        // The caller will copy the actual winning URL and
                        // the checked empty shape before temporary CSS dies.
                        if (!element.inspect_pending_generated_background or (pseudo != .before and pseudo != .after) or
                            out.position != .absolute or out.display != .block or (out.content orelse .suppressed) != .empty)
                            return error.UnprovedBackgroundImageRoute;
                    } else if (!sink.enroll(sink.ctx, consumer, path)) return error.UnprovedBackgroundImageRoute;
                    image.pending_placement = true;
                }
            }
        };
        const direct_control_text = priorities[font_family_index].present and priorities[line_height_index].present and
            priorities[font_index].present and priorities[fieldIndex("color")].present;
        if (local) {
            const properties = try allocator.alloc(vars.Property, resolver.len);
            errdefer allocator.free(properties);
            const custom_storage = try resolver.finish(properties, allocator);
            if (establishes_line_root) if (root_line_lease) |lease| try lease.observeRootLine(current_line_px);
            result.* = .{ .style = out, .author_font_reset_in_chain = author_font_reset, .background_color_paint = retained_background_paint, .background_color_literal_transparent = background_color_literal_transparent, .text_color_inherits_parent = text_color_inherits, .font_weight_authored = weight_authored, .direct_control_text = direct_control_text, .text_align_authored = align_authored, .margin_top_authored = priorities[fieldIndex("margin_top")].present, .margin_bottom_authored = priorities[fieldIndex("margin_bottom")].present, .width_authored = priorities[fieldIndex("width")].present, .height_authored = priorities[fieldIndex("height")].present, .display_authored = priorities[fieldIndex("display")].present, .font_px = font_px, .root_font_px = root_font_px, .custom = properties, .custom_storage = custom_storage };
            return;
        }
        if (establishes_line_root) if (root_line_lease) |lease| try lease.observeRootLine(current_line_px);
        result.* = .{ .style = out, .author_font_reset_in_chain = author_font_reset, .background_color_paint = retained_background_paint, .background_color_literal_transparent = background_color_literal_transparent, .text_color_inherits_parent = text_color_inherits, .font_weight_authored = weight_authored, .direct_control_text = direct_control_text, .text_align_authored = align_authored, .margin_top_authored = priorities[fieldIndex("margin_top")].present, .margin_bottom_authored = priorities[fieldIndex("margin_bottom")].present, .width_authored = priorities[fieldIndex("width")].present, .height_authored = priorities[fieldIndex("height")].present, .display_authored = priorities[fieldIndex("display")].present, .font_px = font_px, .root_font_px = root_font_px, .custom = parent.custom };
    }
};

fn selectorStep(fuel: *usize) ParseError!void {
    if (fuel.* == 0) return error.SelectorLimit;
    fuel.* -= 1;
}

fn matchesChain(parts: []const Compound, target: Element, parents: []const Element) ParseError!bool {
    var fuel: usize = 65_536;
    return matchesChainBounded(parts, target, parents, &fuel);
}

fn matchesChainBounded(parts: []const Compound, target: Element, parents: []const Element, fuel: *usize) ParseError!bool {
    if (parts.len == 1) return parts[0].matches(target, parents, fuel);
    for (parts) |part| if (part.previous == .adjacent or part.previous == .sibling)
        return matchRelative(parts, target, parents, fuel);

    // Retain every candidate ancestor path without exponential backtracking.
    var previous: [max_ancestors + 1]bool = undefined;
    for (parts, 0..) |part, part_i| {
        var previous_parent = false;
        var any_previous = false;
        for (0..parents.len + 1) |index| {
            const e = if (index == parents.len) target else parents[parents.len - index - 1];
            const e_parents = if (index == parents.len) parents else parents[parents.len - index ..];
            const valid = switch (part.previous) {
                .start => part_i == 0,
                .child => previous_parent,
                .descendant => any_previous,
                .adjacent, .sibling => unreachable,
            };
            if (part_i != 0) {
                previous_parent = previous[index];
                any_previous = any_previous or previous_parent;
            }
            previous[index] = valid and try part.matches(e, e_parents, fuel);
        }
    }
    return previous[parents.len];
}

fn matchRelative(parts: []const Compound, target: Element, parents: []const Element, fuel: *usize) ParseError!bool {
    const part = parts[parts.len - 1];
    if (!try part.matches(target, parents, fuel)) return false;
    if (parts.len == 1) return true;
    const rest = parts[0 .. parts.len - 1];
    switch (part.previous) {
        .start => unreachable,
        .child => if (parents.len != 0) return matchRelative(rest, parents[0], parents[1..], fuel),
        .descendant => for (parents, 0..) |parent, i| {
            if (try matchRelative(rest, parent, parents[i + 1 ..], fuel)) return true;
        },
        .adjacent => if (target.previous_element) |e| return matchRelative(rest, e.*, parents, fuel),
        .sibling => {
            var node = target.previous_element;
            while (node) |e| : (node = e.previous_element) {
                if (try matchRelative(rest, e.*, parents, fuel)) return true;
            }
        },
    }
    return false;
}

/// Walk away from a :has() anchor. A relative argument never matches the
/// anchor itself; explicit leading combinators are real transitions. Descendant
/// search uses a bounded spine rather than one stack frame per DOM depth.
fn matchForward(parts: []const Compound, anchor: Element, parents: []const Element, fuel: *usize) ParseError!bool {
    const part = parts[0];
    const rest = parts[1..];
    switch (part.previous) {
        .start => unreachable,
        .adjacent, .sibling => {
            var next = anchor.next_element;
            while (next) |node| : (next = node.next_element) {
                if (try forwardCandidate(part, rest, node.*, parents, fuel)) return true;
                if (part.previous == .adjacent) break;
            }
        },
        .child, .descendant => {
            var node = anchor.first_element_child orelse return false;
            var path: [max_ancestors]Element = undefined;
            var depth = max_ancestors - parents.len;
            if (depth == 0) return error.SelectorLimit;
            @memcpy(path[depth..], parents);
            depth -= 1;
            path[depth] = anchor;
            const boundary = depth;
            while (true) {
                if (try forwardCandidate(part, rest, node.*, path[depth..], fuel)) return true;
                if (part.previous == .descendant) {
                    if (node.first_element_child) |child| {
                        if (depth == 0) return error.SelectorLimit;
                        depth -= 1;
                        path[depth] = node.*;
                        node = child;
                        continue;
                    }
                }
                if (node.next_element) |sibling| {
                    node = sibling;
                    continue;
                }
                while (depth < boundary) {
                    const sibling = path[depth].next_element;
                    depth += 1;
                    if (sibling) |next| {
                        node = next;
                        break;
                    }
                } else return false;
            }
        },
    }
    return false;
}

fn forwardCandidate(part: Compound, rest: []const Compound, node: Element, parents: []const Element, fuel: *usize) ParseError!bool {
    if (!try part.matches(node, parents, fuel)) return false;
    if (rest.len == 0) return true;
    return matchForward(rest, node, parents, fuel);
}

const nth_kinds = [_][]const u8{ "nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type" };
fn parseNth(s: []const u8, i: *usize, kind: @FieldType(Nth, "kind"), scope: ParsedScope) ParseError!Nth {
    if (i.* >= s.len or s[i.*] != '(') return error.UnsupportedSelector;
    i.* += 1;
    const start = i.*;
    while (i.* < s.len and s[i.*] != ')') : (i.* += 1) {
        if (!space(s[i.*])) continue;
        const expression_end = i.*;
        skipSpace(s, i);
        if (i.* >= s.len or s[i.*] == ')') break;
        if (i.* + 2 < s.len and std.ascii.eqlIgnoreCase(s[i.* .. i.* + 2], "of") and (space(s[i.* + 2]) or std.mem.indexOfScalar(u8, ".#[:*", s[i.* + 2]) != null)) {
            if (kind != .child and kind != .last_child) return error.UnsupportedSelector;
            var nth = try parseAnPlusB(trim(s[start..expression_end]), kind);
            i.* += 2;
            nth.filter = try parseFunctionalBody(s, i, false, try scope.enter(false));
            return nth;
        }
    }
    if (i.* == s.len) return error.UnsupportedSelector;
    const raw = trim(s[start..i.*]);
    i.* += 1;
    return parseAnPlusB(raw, kind);
}

fn parseAnPlusB(raw: []const u8, kind: @FieldType(Nth, "kind")) ParseError!Nth {
    if (std.ascii.eqlIgnoreCase(raw, "odd")) return .{ .a = 2, .b = 1, .kind = kind };
    if (std.ascii.eqlIgnoreCase(raw, "even")) return .{ .a = 2, .b = 0, .kind = kind };
    const n = std.ascii.findIgnoreCase(raw, "n") orelse
        return .{ .a = 0, .b = try nthInteger(raw), .kind = kind };
    const prefix = raw[0..n];
    const a: i32 = if (prefix.len == 0 or std.mem.eql(u8, prefix, "+")) 1 else if (std.mem.eql(u8, prefix, "-")) -1 else try nthInteger(prefix);
    const tail = trim(raw[n + 1 ..]);
    if (tail.len == 0) return .{ .a = a, .b = 0, .kind = kind };
    if (tail[0] != '+' and tail[0] != '-') return error.UnsupportedSelector;
    const digits = trim(tail[1..]);
    if (digits.len == 0 or digits[0] == '-' or digits[0] == '+') return error.UnsupportedSelector;
    const b = try nthInteger(digits);
    return .{ .a = a, .b = if (tail[0] == '-') -b else b, .kind = kind };
}

fn nthInteger(raw: []const u8) ParseError!i32 {
    if (raw.len == 0) return error.UnsupportedSelector;
    const start: usize = @intFromBool(raw[0] == '+' or raw[0] == '-');
    if (start == raw.len) return error.UnsupportedSelector;
    for (raw[start..]) |ch| if (!std.ascii.isDigit(ch)) return error.UnsupportedSelector;
    const value = std.fmt.parseInt(i32, raw, 10) catch return error.SelectorLimit;
    if (value < -1_000_000 or value > 1_000_000) return error.SelectorLimit;
    return value;
}

fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \t\r\n\x0c");
}

fn nameStartLen(s: []const u8, at: usize) usize {
    if (at >= s.len) return 0;
    const byte = s[at];
    if (std.ascii.isAlphabetic(byte) or byte == '_') return 1;
    if (byte < 0x80) return 0;
    const len = std.unicode.utf8ByteSequenceLength(byte) catch return 0;
    if (len > s.len - at) return 0;
    const cp = std.unicode.utf8Decode(s[at..][0..len]) catch return 0;
    // CSS Syntax 3 non-ASCII ident code point. Neither UTF-8 lead
    // bytes nor arbitrary non-ASCII scalars imply identifier syntax.
    return switch (cp) {
        0xb7,
        0xc0...0xd6,
        0xd8...0xf6,
        0xf8...0x37d,
        0x37f...0x1fff,
        0x200c,
        0x200d,
        0x203f,
        0x2040,
        0x2070...0x218f,
        0x2c00...0x2fef,
        0x3001...0xd7ff,
        0xf900...0xfdcf,
        0xfdf0...0xfffd,
        0x10000...0x10ffff,
        => len,
        else => 0,
    };
}

fn identStarts(s: []const u8, start: usize) bool {
    if (start >= s.len) return false;
    if (nameStartLen(s, start) != 0) return true;
    return s[start] == '-' and start + 1 < s.len and (nameStartLen(s, start + 1) != 0 or s[start + 1] == '-');
}

fn ident(s: []const u8, offset: *usize) ParseError![]const u8 {
    const start = offset.*;
    if (!identStarts(s, start)) return error.UnsupportedSelector;
    while (offset.* < s.len) {
        const x = s[offset.*];
        const n = if (std.ascii.isDigit(x) or x == '-') 1 else nameStartLen(s, offset.*);
        if (n == 0) break;
        offset.* += n;
    }
    if (offset.* - start > max_ident_bytes) return error.SelectorLimit;
    return s[start..offset.*];
}

fn escapedClassIdent(s: []const u8, offset: *usize) ParseError![]const u8 {
    return boundedEscapedClassIdent(s, offset, max_archive_class_bytes, max_selector_bytes);
}

fn boundedEscapedClassIdent(s: []const u8, offset: *usize, decoded_limit: usize, source_limit: usize) ParseError![]const u8 {
    return boundedEscapedClassIdentFor(s, offset, decoded_limit, source_limit, false);
}

fn relaxedIdentScalarLen(s: []const u8, i: usize) usize {
    if (i >= s.len or s[i] < 0x80) return 0;
    const len = std.unicode.utf8ByteSequenceLength(s[i]) catch return 0;
    if (len > s.len - i) return 0;
    _ = std.unicode.utf8Decode(s[i..][0..len]) catch return 0;
    return len;
}

fn boundedEscapedClassIdentFor(s: []const u8, offset: *usize, decoded_limit: usize, source_limit: usize, legacy_nonascii: bool) ParseError![]const u8 {
    const start = offset.*;
    const starts = start < s.len and (s[start] == '\\' or
        (s[start] == '-' and start + 1 < s.len and s[start + 1] == '\\'));

    const starts_legacy = legacy_nonascii and
        (relaxedIdentScalarLen(s, start) != 0 or (start < s.len and s[start] == '-' and relaxedIdentScalarLen(s, start + 1) != 0));
    if (!starts and !starts_legacy and !identStarts(s, start)) return error.UnsupportedSelector;
    var decoded: usize = 0;
    while (offset.* < s.len) {
        const ch = s[offset.*];
        if (ch == '\\') {
            const part = class_escape.consume(s, offset.*) catch return error.UnsupportedSelector;
            offset.* = part.next;
            decoded += part.len;
        } else {
            const n = if (std.ascii.isDigit(ch) or ch == '-') 1 else if (legacy_nonascii and ch >= 0x80) relaxedIdentScalarLen(s, offset.*) else nameStartLen(s, offset.*);
            if (n == 0) break;
            offset.* += n;
            decoded += n;
        }
        if (decoded > decoded_limit or offset.* - start > source_limit) return error.SelectorLimit;
    }
    return s[start..offset.*];
}

// Only for exact class-token absence. These bounds do not participate in
// compiled selector limits, live class validation, or matcher allocations.
pub const max_archive_class_proof_bytes = 1024;
const max_archive_class_proof_source = 2048;

/// Only a full, single valid class selector may be projected by decoded
/// class-token absence; never infer absence from a substring or malformed list.
pub fn singleArchiveEscapedClass(source: []const u8, buffer: []u8) ?[]const u8 {
    return singleArchiveEscapedClassFor(source, buffer, .portable);
}

/// Browser-qualified tokenization grants absence proof only, never
/// compilation or permission to consume paint for a matching live node.
pub fn singleArchiveEscapedClassFor(source: []const u8, buffer: []u8, profile: SelectorParseProfile) ?[]const u8 {
    if (source.len < 2 or source[0] != '.') return null;
    var i: usize = 1;
    const ident_bytes = boundedEscapedClassIdentFor(source, &i, @min(buffer.len, max_archive_class_proof_bytes), max_archive_class_proof_source, profile == .chromium_158_linux_headless_stock) catch return null;
    if (i != source.len) return null;
    return decodeClassProofToken(ident_bytes, buffer);
}

/// A class is a required host (or a required ancestor for a standalone
/// descendant marker or highlight). Independent of pseudo painting; a present class
/// is not enough to establish either a selector match or its absence.
pub fn archiveRequiredPseudoHostClass(source: []const u8, decoded: []u8) ?[]const u8 {
    return archiveRequiredPseudoHostClassFor(source, decoded, .portable);
}

/// Chromium 158 still accepts all well-formed non-ASCII scalar values
/// in an identifier, unlike the current CSS Syntax 3 restricted set.
/// Only a pinned archive selector's host-absence proof opts into that
/// interpretation. Normal stylesheet compilation remains unchanged.
pub fn archiveRequiredPseudoHostClassFor(source: []const u8, decoded: []u8, profile: SelectorParseProfile) ?[]const u8 {
    if (source.len < 3 or source[0] != '.') return null;
    var at: usize = 1;
    const token = boundedEscapedClassIdentFor(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source, profile == .chromium_158_linux_headless_stock) catch return null;
    const tail = source[at..];
    const pseudo = std.mem.trimStart(u8, tail, " \t\r\n\x0c");
    const host = pseudo.len == tail.len;
    const descendant_capable = [_][]const u8{ "::marker", "::-webkit-details-marker", "::selection" };
    const direct_only = [_][]const u8{
        ":first-line",   "::first-line",           ":first-letter", "::first-letter",
        ":before",       "::before",               ":after",        "::after",
        "::placeholder", "::file-selector-button", "::backdrop",    "::details-content",
    };
    for (descendant_capable) |name| if (std.ascii.eqlIgnoreCase(pseudo, name))
        return decodeClassProofToken(token, decoded);
    if (host) for (direct_only) |name| if (std.ascii.eqlIgnoreCase(pseudo, name))
        return decodeClassProofToken(token, decoded);
    return null;
}

/// A complete .class:state form selector requires the class regardless of
/// focus, HTML validity, or user history. This is only an absence witness:
/// it never compiles an unsupported state on a live subject.
pub fn archiveRequiredFormStateClass(source: []const u8, decoded: []u8) ?[]const u8 {
    if (source.len < 3 or source[0] != '.') return null;
    var at: usize = 1;
    const token = boundedEscapedClassIdent(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source) catch return null;
    const states = [_][]const u8{
        "default",      "checked",       "indeterminate", "placeholder-shown", "autofill",
        "optional",     "required",      "valid",         "invalid",           "user-valid",
        "user-invalid", "in-range",      "out-of-range",  "read-only",         "read-write",
        "focus",        "focus-visible", "focus-within",  "enabled",           "disabled",
        "active",       "hover",
    };
    var count: usize = 0;
    while (at < source.len) {
        if (count == 4 or source[at] != ':') return null;
        at += 1;
        const start = at;
        while (at < source.len and (std.ascii.isAlphabetic(source[at]) or source[at] == '-')) at += 1;
        if (start == at) return null;
        for (states) |state| {
            if (std.ascii.eqlIgnoreCase(source[start..at], state)) break;
        } else return null;
        count += 1;
    }
    if (count == 0) return null;
    return decodeClassProofToken(token, decoded);
}

/// The outer class is necessary in a complete .class:has(:focus-visible)
/// compound, regardless of descendant focus. No :has() state is evaluated.
pub fn archiveRequiredFocusVisibleDescendantClass(source: []const u8, decoded: []u8) ?[]const u8 {
    if (source.len < 3 or source[0] != '.') return null;
    var at: usize = 1;
    const token = boundedEscapedClassIdent(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source) catch return null;
    if (!std.ascii.eqlIgnoreCase(source[at..], ":has(:focus-visible)")) return null;
    return decodeClassProofToken(token, decoded);
}

/// Proof-only selector grammar: a direct leading required class plus
/// validated positive filters, optionally ending at a known pseudo target.
/// No filter or pseudo-element is rendered or matched on a live subject.
pub fn archiveRequiredFilteredHostClass(source: []const u8, decoded: []u8) ?[]const u8 {
    if (source.len < 3 or source.len > max_selector_bytes or source[0] != '.') return null;
    var at: usize = 1;
    const token = boundedEscapedClassIdent(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source) catch return null;
    var count: usize = 0;
    var nth_child = false;
    while (at < source.len and count < 4) : (count += 1) {
        const tail = source[at..];
        if (count == 0 and std.ascii.startsWithIgnoreCase(tail, ":nth-child(")) {
            at += ":nth-child".len;
            const nth = parseNth(source, &at, .child, .{ .escaped_classes = true }) catch return null;
            if (nth.filter != null) return null;
            nth_child = true;
            count = 1;
            break;
        }
        const opener_len: usize = if (std.ascii.startsWithIgnoreCase(tail, ":is("))
            ":is(".len
        else if (std.ascii.startsWithIgnoreCase(tail, ":where("))
            ":where(".len
        else
            break;
        var arm = at + opener_len;
        for (0..max_archive_positive_class_arms) |_| {
            const bound = forgivingBranch(source, arm, true) catch return null;
            if (bound.end == source.len or bound.has_pseudo_element or trim(source[arm..bound.end]).len == 0) return null;
            if (source[bound.end] == ')') {
                at = bound.end + 1;
                break;
            }
            if (source[bound.end] != ',') return null;
            arm = bound.end + 1;
        } else return null;
    }
    if (count == 0) return null;
    const trailing = source[at..];
    if (nth_child) {
        for ([_][]const u8{ ":before", "::before", ":after", "::after" }) |target| {
            if (std.ascii.eqlIgnoreCase(trailing, target)) return decodeClassProofToken(token, decoded);
        }
        return null;
    }
    if (trailing.len == 0) return decodeClassProofToken(token, decoded);
    const pseudo = std.mem.trimStart(u8, trailing, " \t\r\n\x0c");
    for ([_][]const u8{ "::marker", "::-webkit-details-marker" }) |target| {
        if (std.ascii.eqlIgnoreCase(pseudo, target)) return decodeClassProofToken(token, decoded);
    }
    if (pseudo.len == trailing.len and std.ascii.eqlIgnoreCase(pseudo, "::file-selector-button")) return decodeClassProofToken(token, decoded);
    return null;
}

/// Proof-only grammar for a complete two-class conjunction, optionally
/// with positive trailing :active. Group callers must prove every arm.
pub fn archiveRequiredTwoClassState(source: []const u8, decoded: []u8) ?[]const u8 {
    if (source.len < 4 or source.len > max_selector_bytes or source[0] != '.') return null;
    var at: usize = 1;
    const first = boundedEscapedClassIdent(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source) catch return null;
    if (at == source.len or source[at] != '.') return null;
    at += 1;
    _ = ident(source, &at) catch return null;
    if (at != source.len and !std.ascii.eqlIgnoreCase(source[at..], ":active")) return null;
    return decodeClassProofToken(first, decoded);
}

fn consumeArchiveUniversalDescendantClose(source: []const u8, at: *usize) bool {
    if (at.* == source.len or !space(source[at.*])) return false;
    skipSpace(source, at);
    if (!std.mem.startsWith(u8, source[at.*..], "*)")) return false;
    at.* += 2;
    return true;
}

/// A mandatory ancestor in the exact nested, singleton positive shape
/// :is(:is(.class *).qualifier *):not([attribute]). Neither :is() can
/// supply an alternative; the terminal negation is only an extra filter.
pub fn archiveRequiredDoubleDescendantClass(source: []const u8, decoded: []u8) ?[]const u8 {
    const opener = ":is(:is(.";
    if (source.len > max_selector_bytes or !std.ascii.startsWithIgnoreCase(source, opener)) return null;
    var at: usize = opener.len;
    const token = boundedEscapedClassIdent(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source) catch return null;
    if (!consumeArchiveUniversalDescendantClose(source, &at) or at == source.len or source[at] != '.') return null;
    at += 1;
    _ = ident(source, &at) catch return null;
    if (!consumeArchiveUniversalDescendantClose(source, &at)) return null;
    const filter = ":not([";
    if (!std.ascii.startsWithIgnoreCase(source[at..], filter)) return null;
    at += filter.len;
    const attr = readAttribute(source, &at) catch return null;
    if (attr.operator != .present or !std.mem.eql(u8, source[at..], ")")) return null;
    return decodeClassProofToken(token, decoded);
}

/// A class-qualified exact attribute ancestor is required by a bare
/// exact attribute descendant before the generated suffix. The empty
/// :where() is recognized lexically, not interpreted as a style rule.
pub fn archiveRequiredFilteredAttributeAncestorClass(source: []const u8, decoded: []u8) ?[]const u8 {
    if (source.len < 4 or source.len > max_selector_bytes or source[0] != '.') return null;
    var at: usize = 1;
    const token = boundedEscapedClassIdent(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source) catch return null;
    if (at == source.len or source[at] != '[') return null;
    at += 1;
    const ancestor = readAttribute(source, &at) catch return null;
    if (ancestor.operator != .exact or ancestor.case_explicit or at == source.len or !space(source[at])) return null;
    skipSpace(source, &at);
    if (at == source.len or source[at] != '[') return null;
    at += 1;
    const subject = readAttribute(source, &at) catch return null;
    if (subject.operator != .exact or subject.case_explicit) return null;
    if (!std.ascii.eqlIgnoreCase(source[at..], ":before:where()") and
        !std.ascii.eqlIgnoreCase(source[at..], "::before:where()")) return null;
    return decodeClassProofToken(token, decoded);
}

fn decodeClassProofToken(ident_bytes: []const u8, buffer: []u8) ?[]const u8 {
    var i: usize = 0;
    var n: usize = 0;
    while (i < ident_bytes.len) {
        if (ident_bytes[i] == '\\') {
            const part = class_escape.consume(ident_bytes, i) catch return null;
            if (part.len > buffer.len - n) return null;
            @memcpy(buffer[n..][0..part.len], part.bytes[0..part.len]);
            n += part.len;
            i = part.next;
        } else {
            if (n == buffer.len) return null;
            buffer[n] = ident_bytes[i];
            n += 1;
            i += 1;
        }
    }
    return buffer[0..n];
}

/// Whole selector consisting of one positive :where() or :is() with
/// exactly one parsed complex branch. A top-level class in that branch
/// is necessary. Never infer absence from a forgiven alternative.
pub fn archiveRequiredSingleLogicalClass(source: []const u8, decoded: []u8) ?[]const u8 {
    if (source.len == 0 or source.len > max_selector_bytes or
        (!std.ascii.startsWithIgnoreCase(source, ":where(") and !std.ascii.startsWithIgnoreCase(source, ":is("))) return null;
    var i: usize = 0;
    var generated: ?GeneratedTarget = null;
    const whole = parseCompoundDepth(source, &i, .start, &generated, .{ .escaped_classes = true }) catch return null;
    if (i != source.len or generated != null or whole.tag != null or whole.id != null or whole.class_count != 0 or
        whole.tests_count != 1 or whole.tests[0] != .logical or
        (whole.tests[0].logical.kind != .where and whole.tests[0].logical.kind != .any)) return null;
    const args = whole.tests[0].logical.args;
    var parts: [max_selector_parts]Compound = undefined;
    i = 0;
    const parsed = readFunctionalBranch(args.source, &i, false, args.scope, &parts) catch return null;
    if (i != args.source.len) return null;
    for (parsed) |part| if (part.class_count != 0) return decodeClassProofToken(part.classes[0], decoded);
    return null;
}

/// An outer subject class remains necessary in a syntactically checked
/// single compound with a negated pointer test. This does not predict
/// the outcome of hover, and a live subject still needs normal admission.
pub fn archiveRequiredCompoundClass(source: []const u8, decoded: []u8) ?[]const u8 {
    return requiredCompoundClass(source, decoded, true);
}

/// Called only after ordinary compilation fails: keep all supported rules
/// unchanged, and prove a missing mandatory class from the full validated
/// single-compound selector before giving up on an unsupported rule.
pub fn archiveRequiredFailedCompoundClass(source: []const u8, decoded: []u8) ?[]const u8 {
    return requiredCompoundClass(source, decoded, false);
}

fn requiredCompoundClass(source: []const u8, decoded: []u8, only_negated_hover: bool) ?[]const u8 {
    if (source.len < 2 or source.len > max_selector_bytes or source[0] != '.') return null;
    var at: usize = 0;
    var generated: ?GeneratedTarget = null;
    const subject = parseCompoundDepth(source, &at, .start, &generated, .{
        .escaped_classes = true,
        .proof_allow_hover = true,
    }) catch return null;
    if (at != source.len or generated != null or subject.class_count == 0 or subject.tests_count == 0) return null;
    if (only_negated_hover and (subject.tests_count != 1 or
        subject.tests[0] != .logical or subject.tests[0].logical.kind != .not or
        !std.ascii.eqlIgnoreCase(trim(subject.tests[0].logical.args.source), ":hover")))
        return null;
    return decodeClassProofToken(subject.classes[0], decoded);
}

/// Bounded proof for the outer required class of .class:is(...).
/// The full functional branch can be too deep for paint's selector matcher,
/// but CSS token boundaries still make this outer class mandatory. Prove
/// a bounded balanced argument list and the end of the selector; never inspect or
/// admit the branch's unsupported inner selector semantics.
pub fn archiveRequiredDeepPositiveClass(source: []const u8, decoded: []u8) ?[]const u8 {
    if (source.len < 7 or source.len > max_selector_bytes or source[0] != '.') return null;
    var at: usize = 1;
    const token = boundedEscapedClassIdent(source, &at, @min(decoded.len, max_archive_class_proof_bytes), max_archive_class_proof_source) catch return null;
    // Consecutive positive filters are conjunctive. A class token is still
    // necessary with multiple :is()s or with commas nested inside an arm.
    var filters: usize = 0;
    while (at < source.len) {
        if (filters == 4 or !std.ascii.startsWithIgnoreCase(source[at..], ":is(")) return null;
        var start = at + 4;
        for (0..max_archive_positive_class_arms) |_| {
            const branch = forgivingBranch(source, start, true) catch return null;
            if (branch.end == source.len or branch.has_pseudo_element or trim(source[start..branch.end]).len == 0)
                return null;
            switch (source[branch.end]) {
                ')' => {
                    at = branch.end + 1;
                    break;
                },
                ',' => start = branch.end + 1,
                else => return null,
            }
        } else return null;
        filters += 1;
    }
    if (filters == 0) return null;
    return decodeClassProofToken(token, decoded);
}

/// One whole raw outer arm. The depth-aware CSS scanner must distinguish
/// escaped commas, quoted attributes, and nested functional lists.
pub const max_archive_positive_class_arms: usize = 12;

pub fn nextArchivePositiveClassArm(source: []const u8, at: *usize) ?[]const u8 {
    if (source.len > max_selector_bytes * max_archive_positive_class_arms or at.* >= source.len) return null;
    const begin = at.*;
    const branch = forgivingBranch(source, begin, true) catch return null;
    const arm = trim(source[begin..branch.end]);
    if (arm.len == 0 or arm.len > max_selector_bytes) return null;
    if (branch.end == source.len) {
        at.* = source.len;
    } else if (source[branch.end] == ',' and trim(source[branch.end + 1 ..]).len != 0) {
        at.* = branch.end + 1;
    } else return null;
    return arm;
}

fn skipSelectorComments(s: []const u8, i: *usize) ParseError!void {
    while (std.mem.startsWith(u8, s[i.*..], "/*")) {
        const end = std.mem.indexOfPos(u8, s, i.* + 2, "*/") orelse return error.InvalidSyntax;
        i.* = end + 2;
    }
}

fn skipSelectorTrivia(s: []const u8, i: *usize) ParseError!void {
    while (true) {
        skipSpace(s, i);
        if (!std.mem.startsWith(u8, s[i.*..], "/*")) return;
        try skipSelectorComments(s, i);
    }
}

fn space(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n' or c == '\x0c';
}

fn skipSpace(s: []const u8, i: *usize) void {
    while (i.* < s.len and space(s[i.*])) : (i.* += 1) {}
}

fn readAttribute(s: []const u8, i: *usize) ParseError!AttrTest {
    skipSpace(s, i);
    // In the supported DOM projection all admitted attributes have
    // no namespace. Named and wildcard namespace prefixes remain unknown.
    if (i.* < s.len and s[i.*] == '|') i.* += 1;
    var out: AttrTest = .{ .name = try ident(s, i) };
    skipSpace(s, i);
    if (i.* == s.len) return error.InvalidSyntax;
    if (s[i.*] != ']') {
        out.operator = switch (s[i.*]) {
            '=' => .exact,
            '~' => .includes,
            '|' => .dash,
            '^' => .prefix,
            '$' => .suffix,
            '*' => .substring,
            else => return error.UnsupportedSelector,
        };
        if (out.operator != .exact) {
            i.* += 1;
            if (i.* == s.len or s[i.*] != '=') return error.UnsupportedSelector;
        }
        i.* += 1;
        skipSpace(s, i);
        if (i.* == s.len) return error.InvalidSyntax;
        const quote = s[i.*];
        if (quote == '"' or quote == '\'') {
            i.* += 1;
            const start = i.*;
            while (i.* < s.len and s[i.*] != quote) : (i.* += 1) {
                if (s[i.*] == '\\' or s[i.*] < ' ') return error.UnsupportedSelector;
            }
            if (i.* == s.len) return error.InvalidSyntax;
            out.value = s[start..i.*];
            i.* += 1;
        } else {
            out.value = try ident(s, i);
        }
        const before_space = i.*;
        skipSpace(s, i);
        if (i.* < s.len and s[i.*] != ']' and i.* != before_space) {
            const flag = try ident(s, i);
            if (std.ascii.eqlIgnoreCase(flag, "i")) out.nocase = true else if (!std.ascii.eqlIgnoreCase(flag, "s")) return error.UnsupportedSelector;
            out.case_explicit = true;
            skipSpace(s, i);
        }
    }
    if (i.* == s.len or s[i.*] != ']') return error.UnsupportedSelector;
    i.* += 1;
    return out;
}

/// Parse only the syntax of an input subject and one forgiving list of
/// exactly typed HTML attributes. Caller may omit the branch only with a
/// separate complete proof that no input exists. No matching assumption
/// about case-folded enumerated HTML attribute values enters the proof.
pub const MarkerAncestry = struct { class: []const u8, list: []const u8 };

/// A parsed sufficient positive subset of the originating compound. The
/// optional exact :where() only restricts matches, so it is not needed
/// in the topology witness. Anything else remains fully live.
pub fn archiveMarkerAncestry(raw: []const u8) ?MarkerAncestry {
    const marker = "::marker";
    if (!std.mem.endsWith(u8, raw, marker)) return null;
    var positive = raw[0 .. raw.len - marker.len];
    const exclusion = ":where(:not(.not-prose,.not-prose *))";
    if (std.mem.endsWith(u8, positive, exclusion)) positive = positive[0 .. positive.len - exclusion.len];
    if (positive.len == 0 or std.ascii.isWhitespace(positive[positive.len - 1])) return null;
    var parts = std.mem.tokenizeAny(u8, positive, " \t\r\n\x0c");
    const ancestor = parts.next() orelse return null;
    const list = parts.next() orelse return null;
    const subject = parts.next() orelse return null;
    if (parts.next() != null or positive[0] != '.' or ancestor.len < 2 or
        !(std.ascii.eqlIgnoreCase(list, "ol") or std.ascii.eqlIgnoreCase(list, "ul")) or
        !std.ascii.eqlIgnoreCase(subject, "li"))
        return null;
    for (ancestor[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return null;
    return .{ .class = ancestor[1..], .list = list };
}

pub const DescendantAncestry = struct { class: []const u8, intermediate: []const u8, subject: []const u8 };

/// A whole ordinary selector is structurally stronger than its three
/// positive ancestor anchors. Prove absence of those anchors without
/// evaluating the constraints of recognized functional qualifiers.
pub fn archiveDescendantAncestry(source: []const u8) ?DescendantAncestry {
    if (source.len == 0 or source.len > max_selector_bytes or source[0] != '.') return null;
    var i: usize = 0;
    var generated: ?GeneratedTarget = null;
    const ancestor = parseCompound(source, &i, .start, &generated) catch return null;
    if (generated != null or ancestor.tag != null or ancestor.id != null or ancestor.tests_count != 0 or ancestor.class_count != 1 or i == source.len or !space(source[i])) return null;
    skipSpace(source, &i);
    const intermediate = parseCompound(source, &i, .descendant, &generated) catch return null;
    if (generated != null or i == source.len or !space(source[i])) return null;
    skipSpace(source, &i);
    const subject = parseCompound(source, &i, .descendant, &generated) catch return null;
    if (generated != null or i != source.len) return null;
    return .{ .class = ancestor.classes[0], .intermediate = intermediate.tag orelse return null, .subject = subject.tag orelse return null };
}

pub fn archiveAbsentTypedInputShape(raw: []const u8) bool {
    const source = trim(raw);
    var i: usize = 0;
    const host = ident(source, &i) catch return false;
    if (!std.ascii.eqlIgnoreCase(host, "input") or i == source.len or source[i] != ':') return false;
    i += 1;
    const pseudo = ident(source, &i) catch return false;
    if (!std.ascii.eqlIgnoreCase(pseudo, "where") or i == source.len or source[i] != '(') return false;
    i += 1;
    for (0..8) |_| {
        skipSpace(source, &i);
        if (i == source.len or source[i] != '[') return false;
        i += 1;
        const attr = readAttribute(source, &i) catch return false;
        if (!std.ascii.eqlIgnoreCase(attr.name, "type") or attr.operator != .exact or attr.case_explicit) return false;
        skipSpace(source, &i);
        if (i == source.len) return false;
        const boundary = source[i];
        i += 1;
        if (boundary == ')') return i == source.len;
        if (boundary != ',') return false;
    }
    return false;
}

const max_logical_depth = 3;
const max_logical_args = 8;

fn functionalMatches(args: FunctionalArgs, element: Element, parents: []const Element, fuel: *usize) ParseError!bool {
    if (args.relative and !element.relational_tree_complete) return error.UnsupportedSelector;
    const source = args.source;
    if (args.forgiving) {
        var start: usize = 0;
        while (true) {
            const branch = try forgivingBranch(source, start, args.scope.escaped_classes);
            const raw = source[start..branch.end];
            if (!branch.has_pseudo_element and !provablyInvalidForgivingBranch(raw)) {
                var storage: [max_selector_parts]Compound = undefined;
                var i: usize = 0;
                const parts = try readFunctionalBranch(raw, &i, false, args.scope, &storage);
                if (i != raw.len) return error.UnsupportedSelector;
                if (try matchesChainBounded(parts, element, parents, fuel)) return true;
            }
            if (branch.end == source.len) return false;
            if (source[branch.end] != ',') return error.UnsupportedSelector;
            start = branch.end + 1;
        }
    }
    var i: usize = 0;
    while (true) {
        var storage: [max_selector_parts]Compound = undefined;
        const parts = try readFunctionalBranch(source, &i, args.relative, args.scope, &storage);
        if (args.relative) {
            if (try matchForward(parts, element, parents, fuel)) return true;
        } else {
            if (try matchesChainBounded(parts, element, parents, fuel)) return true;
        }
        if (i == source.len) return false;
        std.debug.assert(source[i] == ',');
        i += 1;
    }
}

fn takeCombinator(s: []const u8, i: *usize, fallback: Relation) Relation {
    if (i.* >= s.len) return fallback;
    const relation: Relation = switch (s[i.*]) {
        '>' => .child,
        '+' => .adjacent,
        '~' => .sibling,
        else => return fallback,
    };
    i.* += 1;
    skipSpace(s, i);
    return relation;
}

fn readFunctionalBranch(s: []const u8, i: *usize, relative: bool, scope: ParsedScope, storage: *[max_selector_parts]Compound) ParseError![]const Compound {
    skipSpace(s, i);
    var relation = if (relative) takeCombinator(s, i, .descendant) else .start;
    for (storage, 0..) |*out, index| {
        if (i.* >= s.len or s[i.*] == ')' or s[i.*] == ',') return error.UnsupportedSelector;
        var generated: ?GeneratedTarget = null;
        out.* = try parseCompoundDepth(s, i, relation, &generated, scope);
        if (generated != null) return error.UnsupportedSelector;
        skipSpace(s, i);
        const ends = i.* == s.len or s[i.*] == ')' or s[i.*] == ',';
        if (scope.input_type_where != .none and ends and index == 0 and out.tag == null and out.id == null and
            out.class_count == 0 and out.tests_count == 1 and out.tests[0] == .attr)
        {
            const attr = &out.tests[0].attr;
            attr.native_input_type = attr.operator == .exact and !attr.case_explicit and
                std.ascii.eqlIgnoreCase(attr.name, "type") and
                (scope.input_type_where == .legacy_native or isOrdinaryButtonType(attr.value));
        }
        if (!logicalArgumentSafe(out.*)) return error.UnsupportedSelector;
        if (ends) return storage[0 .. index + 1];
        relation = takeCombinator(s, i, .descendant);
    }
    return error.SelectorLimit;
}

fn logicalArgumentSafe(arg: Compound) bool {
    for (arg.tests[0..arg.tests_count]) |test_| switch (test_) {
        .attr => |attr| {
            if (attr.case_explicit and !attr.nocase) return false;
            if (attr.native_input_type) continue;
            if (attr.operator == .exact and !attr.case_explicit and std.ascii.eqlIgnoreCase(attr.name, "dir")) continue;
            // ARIA states use literal attribute selector comparison; they
            // are not in HTML's default case-insensitive value list. An
            // explicit ASCII i modifier still changes the comparison.
            if (attr.operator == .present or attr.case_explicit or std.ascii.startsWithIgnoreCase(attr.name, "data-") or
                (attr.name.len > 5 and std.ascii.startsWithIgnoreCase(attr.name, "aria-"))) continue;
            if (!std.ascii.eqlIgnoreCase(attr.name, "id") and !std.ascii.eqlIgnoreCase(attr.name, "class") and
                !std.ascii.eqlIgnoreCase(attr.name, "href") and !std.ascii.eqlIgnoreCase(attr.name, "title") and
                !std.ascii.eqlIgnoreCase(attr.name, "hidden")) return false;
        },
        else => {},
    };
    return true;
}

fn parseFunctionalBody(s: []const u8, i: *usize, relative: bool, scope: ParsedScope) ParseError!FunctionalArgs {
    const begin = i.*;
    var rank: u32 = 0;
    for (0..max_logical_args) |_| {
        var storage: [max_selector_parts]Compound = undefined;
        const parts = try readFunctionalBranch(s, i, relative, scope, &storage);
        var branch_rank: u32 = 0;
        for (parts) |part| branch_rank += part.rank();
        rank = @max(rank, branch_rank);
        if (i.* == s.len) return error.UnsupportedSelector;
        if (s[i.*] == ')') {
            const source = s[begin..i.*];
            i.* += 1;
            return .{ .source = source, .rank = rank, .relative = relative, .scope = scope };
        }
        std.debug.assert(s[i.*] == ',');
        i.* += 1;
    }
    return error.SelectorLimit;
}

const ForgivingBranch = struct { end: usize, has_pseudo_element: bool };

/// Find a top-level component boundary without flattening brackets or
/// reinterpreting a comma inside a quoted attribute or nested function.
fn forgivingBranch(s: []const u8, begin: usize, escaped_classes: bool) ParseError!ForgivingBranch {
    var stack: [24]u8 = undefined;
    var depth: usize = 0;
    var quote: ?u8 = null;
    var pseudo = false;
    var i = begin;
    while (i < s.len) : (i += 1) {
        const ch = s[i];
        // Skip the same CSS name escape that the subsequent class
        // parser will consume. An escaped comma, bracket or parenthesis
        // is part of its name token, never a function boundary.
        if (ch == 0) return error.UnsupportedSelector;
        if (ch == '\\') {
            if (!escaped_classes or quote != null) return error.UnsupportedSelector;
            const part = class_escape.consume(s, i) catch return error.UnsupportedSelector;
            i = part.next - 1;
            continue;
        }
        if (quote) |q| {
            if (q == ch) quote = null;
            continue;
        }
        if (std.mem.startsWith(u8, s[i..], "/*")) {
            const end = std.mem.indexOfPos(u8, s, i + 2, "*/") orelse return error.UnsupportedSelector;
            i = end + 1;
            continue;
        }
        switch (ch) {
            '\'', '"' => quote = ch,
            '[', '(' => {
                if (depth == stack.len) return error.SelectorLimit;
                stack[depth] = if (ch == '[') ']' else ')';
                depth += 1;
            },
            ']', ')' => {
                if (depth == 0 and ch == ')') return .{ .end = i, .has_pseudo_element = pseudo };
                if (depth == 0 or stack[depth - 1] != ch) return error.UnsupportedSelector;
                depth -= 1;
            },
            ',' => if (depth == 0) return .{ .end = i, .has_pseudo_element = pseudo },
            ':' => if (depth == 0) {
                var next = i + 1;
                if (next < s.len and s[next] == ':') {
                    pseudo = true;
                } else if (ident(s, &next)) |name| {
                    for ([_][]const u8{ "before", "after", "first-letter", "first-line" }) |legacy| {
                        if (std.ascii.eqlIgnoreCase(name, legacy)) pseudo = true;
                    }
                } else |_| {}
            },
            '{', '}' => return error.UnsupportedSelector,
            else => {},
        }
    }
    if (quote != null or depth != 0) return error.UnsupportedSelector;
    return .{ .end = s.len, .has_pseudo_element = pseudo };
}

fn provablyInvalidForgivingBranch(raw: []const u8) bool {
    const branch = betweenRules(raw) catch return false;
    return branch.len == 0 or std.mem.indexOfScalar(u8, ">+~", branch[0]) != null or definitelyMalformedSelectorList(branch);
}

fn parseForgivingBody(s: []const u8, i: *usize, scope: ParsedScope) ParseError!FunctionalArgs {
    const begin = i.*;
    var rank: u32 = 0;
    var authored_button_type_arm = false;
    for (0..max_logical_args) |_| {
        const branch = try forgivingBranch(s, i.*, scope.escaped_classes);
        if (branch.end == s.len) return error.UnsupportedSelector;
        const raw = s[i.*..branch.end];
        if (!branch.has_pseudo_element and !provablyInvalidForgivingBranch(raw)) {
            var storage: [max_selector_parts]Compound = undefined;
            var off: usize = 0;
            const parts = try readFunctionalBranch(raw, &off, false, scope, &storage);
            if (off != raw.len) return error.UnsupportedSelector;
            var branch_rank: u32 = 0;
            for (parts) |part| {
                branch_rank += part.rank();
                if (scope.input_type_where == .ordinary_button and part.tests_count == 1 and
                    part.tests[0] == .attr and part.tests[0].attr.native_input_type)
                    authored_button_type_arm = true;
            }
            rank = @max(rank, branch_rank);
        }
        i.* = branch.end + 1;
        if (s[branch.end] == ')') return .{
            .source = s[begin..branch.end],
            .rank = rank,
            .relative = false,
            .scope = scope,
            .forgiving = true,
            .authored_button_type_arm = authored_button_type_arm,
        };
    }
    return error.SelectorLimit;
}

fn isOrdinaryButtonType(raw: []const u8) bool {
    for ([_][]const u8{ "button", "reset", "submit" }) |value|
        if (std.ascii.eqlIgnoreCase(raw, value)) return true;
    return false;
}

fn parseLogical(s: []const u8, i: *usize, kind: LogicalKind, scope: ParsedScope, input_type_where: InputTypeCondition) ParseError!Logical {
    if (i.* >= s.len or s[i.*] != '(') return error.UnsupportedSelector;
    i.* += 1;
    var nested = try scope.enter(kind == .has);
    nested.input_type_where = input_type_where;
    return .{ .kind = kind, .args = if (kind == .any or kind == .where)
        try parseForgivingBody(s, i, nested)
    else
        try parseFunctionalBody(s, i, kind == .has, nested) };
}

fn parseCompound(s: []const u8, i: *usize, previous: Relation, generated: *?GeneratedTarget) ParseError!Compound {
    return parseCompoundDepth(s, i, previous, generated, .{});
}

fn parseCompoundDepth(s: []const u8, i: *usize, previous: Relation, generated: *?GeneratedTarget, scope: ParsedScope) ParseError!Compound {
    while (std.mem.startsWith(u8, s[i.*..], "/*")) {
        try skipSelectorComments(s, i);
        skipSpace(s, i);
    }
    const start = i.*;
    var out: Compound = .{ .previous = previous };
    if (i.* == s.len) return error.InvalidSyntax;
    const first = s[i.*];
    if (first == '*') {
        i.* += 1;
    } else if (first != '.' and first != '#' and first != '[' and first != ':') {
        out.tag = try ident(s, i);
    }
    while (i.* < s.len) {
        try skipSelectorComments(s, i);
        if (i.* == s.len) break;
        const sigil = s[i.*];
        if (space(sigil) or sigil == '>' or sigil == '+' or sigil == '~' or sigil == ',' or (sigil == ')' and scope.depth != 0)) break;
        i.* += 1;
        switch (sigil) {
            '.' => {
                if (out.class_count == max_selector_classes) return error.SelectorLimit;
                try skipSelectorComments(s, i);
                out.classes[out.class_count] = if (scope.escaped_classes) try escapedClassIdent(s, i) else try ident(s, i);
                out.class_count += 1;
            },
            '#' => {
                if (out.id != null) return error.UnsupportedSelector;
                out.id = try ident(s, i);
            },
            '[' => {
                if (out.tests_count == max_tests) return error.SelectorLimit;
                out.tests[out.tests_count] = .{ .attr = try readAttribute(s, i) };
                out.tests_count += 1;
            },
            ':' => {
                const double = i.* < s.len and s[i.*] == ':';
                if (double) i.* += 1;
                const name = try ident(s, i);
                // No top-layer activation in this authenticated, pristine,
                // scripts-off initial frame. Author syntax still remains valid
                // and distinct from unrelated selector-list entries.
                const pseudo_target = if (scope.escaped_classes and double and std.ascii.eqlIgnoreCase(name, "backdrop"))
                    GeneratedTarget.archive_inactive_backdrop
                else if (scope.allow_selection and double and std.ascii.eqlIgnoreCase(name, "selection"))
                    GeneratedTarget.selection
                else if (scope.allow_file_selector_button and double and std.ascii.eqlIgnoreCase(name, "file-selector-button"))
                    GeneratedTarget.file_selector_button
                else if (scope.standalone_dormant_control != null and double)
                    scope.standalone_dormant_control
                else if (scope.allow_native_input_parts and double and std.ascii.startsWithIgnoreCase(name, "-webkit-"))
                    NativeInputParts.parseTarget(GeneratedTarget, name)
                else
                    keyword(name, GeneratedTarget, &.{ .{ "before", .before }, .{ "after", .after }, .{ "first-letter", .first_letter }, .{ "placeholder", .placeholder } }) catch null;
                if (pseudo_target) |target| {
                    if (target == .placeholder and !double) return error.UnsupportedSelector;
                    try skipSelectorComments(s, i);
                    if (i.* < s.len and !space(s[i.*]) and s[i.*] != ',') return error.UnsupportedSelector;
                    generated.* = target;
                    break;
                }
                if (double) return error.UnsupportedSelector;
                if (out.tests_count == max_tests) return error.SelectorLimit;
                const logical_kind = keyword(name, LogicalKind, &.{ .{ "is", .any }, .{ "where", .where }, .{ "not", .not }, .{ "has", .has } }) catch null;
                if (logical_kind) |kind| {
                    const matching_input_where = kind == .where and
                        (if (out.tag) |tag| std.ascii.eqlIgnoreCase(tag, "input") else false);
                    const input_type_where: InputTypeCondition = if (matching_input_where and scope.allow_native_input_parts)
                        .legacy_native
                    else if (matching_input_where and scope.allow_ordinary_button_type_where and scope.depth == 0 and
                        out.class_count == 0 and out.id == null and out.tests_count == 0)
                        .ordinary_button
                    else
                        .none;
                    const logic = try parseLogical(s, i, kind, scope, input_type_where);
                    // Preserve the historical single-attribute :not witness for
                    // the separately audited static positive-hover projection.
                    out.tests[out.tests_count] = if (kind == .not) single_not: {
                        const argument = trim(logic.args.source);
                        if (argument.len > 0 and argument[0] == '[') {
                            var at: usize = 1;
                            if (readAttribute(argument, &at)) |attr| {
                                if (at == argument.len) break :single_not .{ .not_attr = attr };
                            } else |_| {}
                        }
                        break :single_not .{ .logical = logic };
                    } else .{ .logical = logic };
                    out.tests_count += 1;
                    continue;
                }
                // In a stylesheet without @scope, the document scope
                // is the root. Explicit scope inside a relative selector
                // needs separate anchoring and stays outside this lane.
                if (std.ascii.eqlIgnoreCase(name, "scope")) {
                    if (scope.inside_has) return error.UnsupportedSelector;
                    out.tests[out.tests_count] = .{ .pseudo = .root };
                    out.tests_count += 1;
                    continue;
                }
                if (std.ascii.eqlIgnoreCase(name, "lang")) {
                    out.tests[out.tests_count] = .{ .lang = try Language.parse(s, i) };
                    out.tests_count += 1;
                    continue;
                }
                if (std.ascii.eqlIgnoreCase(name, "dir")) {
                    if (i.* == s.len or s[i.*] != '(') return error.UnsupportedSelector;
                    const end = std.mem.indexOfScalarPos(u8, s, i.* + 1, ')') orelse return error.UnsupportedSelector;
                    const dir = keyword(trim(s[i.* + 1 .. end]), Direction, &.{ .{ "ltr", .ltr }, .{ "rtl", .rtl } }) catch return error.UnsupportedSelector;
                    out.tests[out.tests_count] = .{ .dir = dir };
                    out.tests_count += 1;
                    i.* = end + 1;
                    continue;
                }
                if (scope.history_free) {
                    const history_pseudo = keyword(name, Pseudo, &.{
                        .{ "visited", .history_free_visited }, .{ "link", .history_free_link }, .{ "any-link", .history_free_link },
                    }) catch null;
                    if (history_pseudo) |kind| {
                        if (i.* < s.len and s[i.*] == '(') return error.UnsupportedSelector;
                        out.tests[out.tests_count] = .{ .pseudo = kind };
                        out.tests_count += 1;
                        continue;
                    }
                }
                // The authenticated capture has a document-scoped CSS
                // source and no ShadowRoot style or script activation.
                // :host is a valid selector here, but selects nothing;
                // it must not invalidate the entire comma-separated list.
                if (scope.escaped_classes and std.ascii.eqlIgnoreCase(name, "host") and (i.* == s.len or s[i.*] != '(')) {
                    out.tests[out.tests_count] = .{ .pseudo = .archive_document_unmatched_host };
                    out.tests_count += 1;
                    continue;
                }
                if (scope.proof_allow_hover and std.ascii.eqlIgnoreCase(name, "hover") and (i.* == s.len or s[i.*] != '(')) {
                    out.tests[out.tests_count] = .{ .pseudo = .proof_hover };
                    out.tests_count += 1;
                    continue;
                }
                if (scope.proof_extra_input) |witness| {
                    if (witness != .hover and std.ascii.eqlIgnoreCase(name, witness.name()) and (i.* == s.len or s[i.*] != '(')) {
                        out.tests[out.tests_count] = .{ .pseudo = witness.pseudo() };
                        out.tests_count += 1;
                        continue;
                    }
                }
                for (nth_kinds, 0..) |nth_name, n| {
                    if (!std.ascii.eqlIgnoreCase(name, nth_name)) continue;
                    out.tests[out.tests_count] = .{ .nth = try parseNth(s, i, @fromBackingInt(@intCast(n)), scope) };
                    out.tests_count += 1;
                    break;
                } else {
                    out.tests[out.tests_count] = .{ .pseudo = keyword(name, Pseudo, &.{
                        .{ "root", .root },                 .{ "empty", .empty },                         .{ "checked", .checked },             .{ "enabled", .enabled },
                        .{ "disabled", .disabled },         .{ "first-child", .first_child },             .{ "last-child", .last_child },       .{ "only-child", .only_child },
                        .{ "focus", .focus },               .{ "focus-within", .focus_within },           .{ "first-of-type", .first_of_type }, .{ "last-of-type", .last_of_type },
                        .{ "only-of-type", .only_of_type }, .{ "placeholder-shown", .placeholder_shown }, .{ "required", .required },           .{ "optional", .optional },
                        .{ "target", .fragment_target },
                    }) catch return error.UnsupportedSelector };
                    out.tests_count += 1;
                }
            },
            else => return error.UnsupportedSelector,
        }
    }
    if (i.* == start) return error.InvalidSyntax;
    return out;
}

/// Validate the exact native selector subset used as a static positive-hover
/// prefix. Combinators, generated targets, and unsupported modifier syntax
/// cannot become certificate witnesses.
pub fn isSupportedElementCompoundSelector(selector: []const u8) bool {
    if (selector.len == 0 or selector.len > max_selector_bytes) return false;
    var offset: usize = 0;
    var generated: ?GeneratedTarget = null;
    const compound = parseCompound(selector, &offset, .start, &generated) catch return false;
    if (generated != null or offset != selector.len) return false;
    for (compound.tests[0..compound.tests_count]) |qualifier| {
        switch (qualifier) {
            .attr, .not_attr => |attr| {
                // Chromium may reject the explicit CSS ASCII-case-sensitive
                // flag. Never activate a live sibling by deleting such a branch.
                if (attr.case_explicit and !attr.nocase) return false;
            },
            .pseudo => |pseudo| if (pseudo == .empty) return false,
            .nth, .logical, .lang, .dir => return false, // do not strengthen a separate static projection witness
        }
    }
    return true;
}

/// Positive outer hover is necessary regardless of trailing valid logical
/// filters. A nested, negated, quoted or forgiving alternative is no witness.
pub fn archivePositiveHover(source: []const u8) bool {
    return archivePositiveHoverFor(source, false);
}

/// The initial-pointer proof can admit a known CSS escape grammar without
/// treating a quoted, escaped or nested occurrence of ":hover" as a test.
pub fn archivePositiveHoverFor(source: []const u8, escaped_classes: bool) bool {
    return archivePositiveInputArm(source, escaped_classes, .hover);
}

pub const ArchivedInputState = enum {
    hover,
    focus_visible,
    active,

    fn name(state: ArchivedInputState) []const u8 {
        return switch (state) {
            .hover => "hover",
            .focus_visible => "focus-visible",
            .active => "active",
        };
    }

    fn pseudo(state: ArchivedInputState) Pseudo {
        return switch (state) {
            .hover => .proof_hover,
            .focus_visible => .proof_focus_visible,
            .active => .proof_active,
        };
    }
};

/// Require a direct parsed positive pseudo in every outer arm. Nesting,
/// unsupported generated targets and malformed branches buy no proof.
/// Terminal before/after may only inherit a prior originating hover test.
pub fn archiveAllArmsRequireInput(source: []const u8, witness: ArchivedInputState) bool {
    var at: usize = 0;
    var count: usize = 0;
    while (at < source.len) {
        if (count == max_archive_positive_class_arms) return false;
        const arm = nextArchivePositiveClassArm(source, &at) orelse return false;
        if (!archivePositiveInputArm(arm, true, witness)) return false;
        count += 1;
    }
    return count != 0;
}

fn rtlAttributeTest(attr: AttrTest) bool {
    return attr.operator == .exact and !attr.case_explicit and
        std.ascii.eqlIgnoreCase(attr.name, "dir") and std.ascii.eqlIgnoreCase(attr.value, "rtl");
}

/// Parse proof syntax using the same selector parser, but require a known
/// frozen exact [dir=rtl] witness for every outer arm. Only a direct
/// positive :is() or :where() may supply it; never rewrite its alternatives.
pub fn archiveAllArmsRequireRtlAttribute(source: []const u8) bool {
    const scope: ParsedScope = .{ .escaped_classes = true };
    var at: usize = 0;
    var count: usize = 0;
    while (at < source.len) {
        if (count == max_archive_positive_class_arms) return false;
        const arm = nextArchivePositiveClassArm(source, &at) orelse return false;
        var parts: [max_selector_parts]Compound = undefined;
        var off: usize = 0;
        const parsed = readFunctionalBranch(arm, &off, false, scope, &parts) catch return false;
        if (off != arm.len) return false;
        var pinned = false;
        for (parsed) |part| {
            for (part.tests[0..part.tests_count]) |qualifier| {
                if (qualifier != .logical or (qualifier.logical.kind != .any and qualifier.logical.kind != .where)) continue;
                if (rtlLogicalArms(qualifier.logical.args)) pinned = true;
            }
        }
        if (!pinned) return false;
        count += 1;
    }
    return count != 0;
}

fn rtlLogicalArms(args: FunctionalArgs) bool {
    var at: usize = 0;
    var count: usize = 0;
    while (at < args.source.len) {
        if (count == max_logical_args) return false;
        const arm = nextArchivePositiveClassArm(args.source, &at) orelse return false;
        var parts: [max_selector_parts]Compound = undefined;
        var off: usize = 0;
        const parsed = readFunctionalBranch(arm, &off, false, args.scope, &parts) catch return false;
        if (off != arm.len or parsed.len > 2) return false;
        const first = parsed[0];
        if (first.tag != null or first.id != null or first.class_count != 0 or first.tests_count != 1 or
            first.tests[0] != .attr or !rtlAttributeTest(first.tests[0].attr)) return false;
        if (parsed.len == 2) {
            const last = parsed[1];
            if (last.previous != .descendant or last.tag != null or last.id != null or last.class_count != 0 or last.tests_count != 0)
                return false;
        }
        count += 1;
    }
    return count != 0;
}

fn archivePositiveInputArm(source: []const u8, escaped_classes: bool, witness: ArchivedInputState) bool {
    if (source.len == 0 or source.len > max_selector_bytes) return false;
    var i: usize = 0;
    var found = false;
    var ancestor_pin = false;
    var relation: Relation = .start;
    for (0..max_selector_parts) |_| {
        if (relation == .adjacent or relation == .sibling) ancestor_pin = false;
        var generated: ?GeneratedTarget = null;
        const part = parseCompoundDepth(source, &i, relation, &generated, .{ .proof_allow_hover = witness == .hover, .proof_extra_input = witness, .escaped_classes = escaped_classes }) catch return false;
        if (generated) |target| {
            // The generated box can only exist on a matching terminal
            // origin. A previously parsed ancestor's positive :hover is
            // still required. Do not infer state from the pseudo, attached
            // host, a later token, or any other generated target.
            skipSelectorTrivia(source, &i) catch return false;
            return escaped_classes and witness == .hover and ancestor_pin and i == source.len and
                (target == .before or target == .after);
        }
        for (part.tests[0..part.tests_count]) |test_| {
            if (test_ == .pseudo and test_.pseudo == witness.pseudo()) {
                found = true;
                ancestor_pin = true;
            }
        }
        skipSelectorTrivia(source, &i) catch return false;
        if (i == source.len) return found;
        if (source[i] == ',' or source[i] == ')') return false;
        relation = takeCombinator(source, &i, .descendant);
    }
    return false;
}

/// File-selector-button has a real originating input element. A positive
/// :hover on that host is a prerequisite, not a state of the pseudo-element.
pub fn archiveRequiredFileButtonHostHover(source: []const u8) bool {
    const suffix = "::file-selector-button";
    if (source.len <= suffix.len or source.len > max_selector_bytes) return false;
    const host_end = source.len - suffix.len;
    if (!std.ascii.eqlIgnoreCase(source[host_end..], suffix)) return false;
    const host = source[0..host_end];
    // A direct, complete, singly hosted origin avoids accidentally treating
    // an unsupported descendant pseudo-element shape as host syntax.
    if (trim(host).len != host.len or host[0] != '.') return false;
    var end: usize = 0;
    var generated: ?GeneratedTarget = null;
    const compound = parseCompoundDepth(host, &end, .start, &generated, .{ .escaped_classes = true, .proof_allow_hover = true }) catch return false;
    if (end != host.len or generated != null or compound.class_count == 0) return false;
    for (compound.tests[0..compound.tests_count]) |test_| {
        if (test_ == .pseudo and test_.pseudo == .proof_hover) return true;
    }
    return false;
}

/// The whole outer compound contains a positive functional filter with
/// exactly one branch, and a necessary element in that branch directly
/// requires :hover. No truth inference through :not/:has or alternatives.
pub fn archiveRequiredNestedHover(source: []const u8) bool {
    if (source.len == 0 or source.len > max_selector_bytes) return false;
    var end: usize = 0;
    var generated: ?GeneratedTarget = null;
    const outer = parseCompoundDepth(source, &end, .start, &generated, .{ .escaped_classes = true, .proof_allow_hover = true }) catch return false;
    if (end != source.len or generated != null) return false;
    // If there is no outer class, admit only a standalone positive logical
    // selector. In either shape we still need one entire, non-forgiven branch.
    if (outer.class_count == 0 and (outer.tag != null or outer.id != null or outer.tests_count != 1 or
        (!std.ascii.startsWithIgnoreCase(source, ":is(") and !std.ascii.startsWithIgnoreCase(source, ":where(")))) return false;
    for (outer.tests[0..outer.tests_count]) |test_| {
        if (test_ != .logical or (test_.logical.kind != .any and test_.logical.kind != .where)) continue;
        const args = test_.logical.args;
        var storage: [max_selector_parts]Compound = undefined;
        var i: usize = 0;
        const parts = readFunctionalBranch(args.source, &i, false, args.scope, &storage) catch continue;
        if (i != args.source.len) continue; // another forgiving arm can match without hover
        for (parts) |part| for (part.tests[0..part.tests_count]) |required|
            if (required == .pseudo and required.pseudo == .proof_hover) return true;
    }
    return false;
}

fn parseSelectors(program: *Program, s: []const u8, per_rule_limit: usize, profile: SourceProfile, authority: CaptureSelectorAuthority) ParseError!Span {
    const standalone_control = authority.target(GeneratedTarget, s);
    const start = program.selectors_count;
    var i: usize = 0;
    while (true) {
        if (program.selectors_count == program.selectorView().len or program.selectors_count - start == per_rule_limit)
            return error.SelectorLimit;
        try skipSelectorTrivia(s, &i);
        const selector_start = i;
        const parts_start = program.parts_count;
        var rank: u32 = 0;
        var relation: Relation = .start;
        var generated: ?GeneratedTarget = null;
        while (true) {
            if (program.parts_count == program.partView().len or program.parts_count - parts_start == max_selector_parts)
                return error.SelectorLimit;
            const part = try parseCompoundDepth(s, &i, relation, &generated, .{ .history_free = profile.historyFree(), .escaped_classes = profile.archiveEscapes(), .allow_selection = profile.retainsSelection(), .allow_file_selector_button = profile.admitsFileButton(), .allow_native_input_parts = profile.nativeInputParts(), .standalone_dormant_control = standalone_control, .allow_ordinary_button_type_where = authority.ordinary_button_type_where });
            if (i - selector_start > max_selector_bytes) return error.SelectorLimit;
            if (program.captured) |store| store.parts[program.parts_count] = part else program.parts[program.parts_count] = part;
            program.parts_count += 1;
            rank += part.rank();
            try skipSelectorTrivia(s, &i);
            if (i == s.len or s[i] == ',') break;
            if (generated != null) return error.UnsupportedSelector;
            relation = switch (s[i]) {
                '>' => .child,
                '+' => .adjacent,
                '~' => .sibling,
                else => .descendant,
            };
            if (relation != .descendant) {
                i += 1;
                try skipSelectorTrivia(s, &i);
            }
        }
        const selector: Selector = .{ .parts = .{ .start = parts_start, .end = program.parts_count }, .rank = rank + @as(u32, @intFromBool(generated != null)), .generated = generated };
        if (program.captured) |store| store.selectors[program.selectors_count] = selector else program.selectors[program.selectors_count] = selector;
        program.selectors_count += 1;
        const native_input = if (generated) |target| NativeInputParts.required(target) else 0;
        if (standalone_control) |dormant| {
            // The exact selector was recognized up front. It must still
            // reach the normal terminal parser and resulting source rule.
            if (generated != dormant) return error.UnsupportedSelector;
            if (dormant == .ua_search_decoration)
                program.has_independent_dormant_search_decoration = true
            else if (NativeInputParts.TemporalReset.fromTarget(dormant) != null)
                program.has_independent_dormant_temporal_reset = true
            else if (NativeInputParts.SpinReset.fromTarget(dormant) != null)
                program.has_independent_dormant_spin_reset = true
            else
                return error.UnsupportedSelector;
        } else program.native_input_required |= native_input;
        program.has_generated = program.has_generated or (generated != null and generated != .selection and native_input == 0);
        program.has_selection = program.has_selection or generated == .selection;
        program.has_file_selector_button = program.has_file_selector_button or generated == .file_selector_button;
        program.has_first_letter = program.has_first_letter or generated == .first_letter;
        program.has_placeholder = program.has_placeholder or generated == .placeholder;
        if (i == s.len) break;
        i += 1; // separator; next iteration rejects a trailing comma.
    }
    return .{ .start = start, .end = program.selectors_count };
}

fn zeroBackgroundPositions(raw: []const u8) bool {
    var tokens = std.mem.tokenizeAny(u8, raw, " \t\r\n\x0c");
    const horizontal = tokens.next() orelse return false;
    const vertical = tokens.next() orelse return false;
    return tokens.next() == null and std.mem.eql(u8, horizontal, "0") and std.mem.eql(u8, vertical, "0");
}

fn keyword(value: []const u8, comptime T: type, comptime names: []const struct { []const u8, T }) ParseError!T {
    inline for (names) |pair| {
        if (std.ascii.eqlIgnoreCase(value, pair[0])) return pair[1];
    }
    return error.UnsupportedValue;
}

fn parseColor(value: []const u8) ParseError!Color {
    if (@import("color_cssom.zig").paintFunction(value)) |rgb| return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] };
    if (@import("absolute_color.zig").parse(value)) |rgb| return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] };
    if (@import("cylindrical_color.zig").parse(value)) |rgb| return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] };
    if (@import("rgb.zig").analyze(value)) |result| return switch (result) {
        .opaque_rgb => |rgb| .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] },
        .translucent => error.UnsupportedAlphaColor,
        .invalid, .unsupported => error.UnsupportedValue,
    };
    if (value.len != 0 and value[0] != '#') {
        const rgb = @import("named_colors.zig").lookup(value) orelse return error.UnsupportedValue;
        return .{ .r = @truncate(rgb >> 16), .g = @truncate(rgb >> 8), .b = @truncate(rgb) };
    }
    if ((value.len != 7 and value.len != 4) or value[0] != '#') return error.UnsupportedValue;
    for (value[1..]) |digit| if (!std.ascii.isHex(digit)) return error.UnsupportedValue;
    if (value.len == 4) return .{
        .r = (std.fmt.parseInt(u8, value[1..2], 16) catch unreachable) * 17,
        .g = (std.fmt.parseInt(u8, value[2..3], 16) catch unreachable) * 17,
        .b = (std.fmt.parseInt(u8, value[3..4], 16) catch unreachable) * 17,
    };
    return .{
        .r = std.fmt.parseInt(u8, value[1..3], 16) catch unreachable,
        .g = std.fmt.parseInt(u8, value[3..5], 16) catch unreachable,
        .b = std.fmt.parseInt(u8, value[5..7], 16) catch unreachable,
    };
}

/// CSS Backgrounds 3, single zero-blur inset layer. Certify the
/// used spread against the final padding box before painting it.
pub fn transitionSeconds(raw: []const u8) bool {
    if (raw.len < 2 or raw[raw.len - 1] != 's') return false;
    const n = font.number(raw[0 .. raw.len - 1]) orelse return false;
    return std.math.isFinite(n) and n >= 0 and n <= 60;
}

fn exteriorShadowLength(value: []const u8) ParseError!font.Length {
    const n = font.parse(value) orelse return error.UnsupportedValue;
    if (n.unit == .percent) return error.UnsupportedValue;
    return n;
}

// A list containing the complete keyword none is invalid regardless of
// the other layers. Do not confuse commas in functional color syntax, or
// speculate about escapes, comments, strings or deferred substitution.
fn invalidNoneShadowList(raw: []const u8) bool {
    if (std.mem.indexOfAny(u8, raw, "\\\"'[]{}") != null or std.mem.indexOf(u8, raw, "/*") != null) return false;
    var start: usize = 0;
    var depth: usize = 0;
    var comma = false;
    var none = false;
    for (0..raw.len + 1) |i| {
        if (i == raw.len or (depth == 0 and raw[i] == ',')) {
            if (depth != 0 or i == start) return false;
            const layer = trim(raw[start..i]);
            if (layer.len == 0) return false;
            none = none or std.ascii.eqlIgnoreCase(layer, "none");
            if (i == raw.len) return comma and none;
            comma = true;
            start = i + 1;
            continue;
        }
        if (raw[i] == '(') depth += 1;
        if (raw[i] == ')') {
            if (depth == 0) return false;
            depth -= 1;
        }
    }
    unreachable;
}

// The two mandatory offsets are adjacent; the optional blur/spread
// are contiguous. Accept the same square no-blur opaque inset when
// the named/RGB color and inset keyword appear before or after lengths.
fn unorderedOpaqueInsetShadow(value: []const u8) ParseError!BoxShadow {
    var tokens: Visual.Tokens = .{ .raw = value };
    var inset = false;
    var color: ?Color = null;
    var terms: [4][]const u8 = undefined;
    var count: usize = 0;
    var closed_lengths = false;
    while (try tokens.next()) |token| {
        if (std.ascii.eqlIgnoreCase(token, "inset")) {
            if (inset) return error.UnsupportedValue;
            inset = true;
        } else if (font.parse(token) != null) {
            if (closed_lengths or count == terms.len) return error.UnsupportedValue;
            terms[count] = token;
            count += 1;
            continue;
        } else if (color == null and !containsCurrentColor(token)) {
            const ink = try parseColor(token);
            if (ink.a != 255) return error.UnsupportedValue;
            color = ink;
        } else return error.UnsupportedValue;
        closed_lengths = count != 0;
    }
    if (!inset or count < 2) return error.UnsupportedValue;
    if (count >= 3 and try pixels(terms[2], true) != 0) return error.UnsupportedValue;
    return .{ .inset = .{
        .x = try signedPixels(terms[0]),
        .y = try signedPixels(terms[1]),
        .spread = if (count == 4) try pixels(terms[3], true) else 0,
        .color = color orelse return error.UnsupportedValue,
    } };
}

fn boxShadow(value: []const u8, extended: bool) ParseError!BoxShadow {
    if (std.ascii.eqlIgnoreCase(value, "none")) return .none;
    if (unorderedOpaqueInsetShadow(value)) |inset| return inset else |_| {}
    var tokens: Visual.Tokens = .{ .raw = value };
    const first = (try tokens.next()) orelse return error.UnsupportedValue;
    if (!std.ascii.eqlIgnoreCase(first, "inset")) {
        const x = try exteriorShadowLength(first);
        const y = try exteriorShadowLength((try tokens.next()) orelse return error.UnsupportedValue);
        const blur = try exteriorShadowLength((try tokens.next()) orelse return error.UnsupportedValue);
        if (blur.magnitude < 0) return error.UnsupportedValue;
        var color_text = (try tokens.next()) orelse return error.UnsupportedValue;
        var spread: font.Length = .{ .magnitude = 0, .unit = .px };
        if (font.parse(color_text)) |length| {
            if (length.unit == .percent or (!extended and length.magnitude != 0)) return error.UnsupportedValue;
            spread = length;
            color_text = (try tokens.next()) orelse return error.UnsupportedValue;
        }
        if ((try tokens.next()) != null) return error.UnsupportedValue;
        if (!(std.ascii.eqlIgnoreCase(color_text, "black") or std.ascii.eqlIgnoreCase(color_text, "transparent") or
            std.ascii.startsWithIgnoreCase(color_text, "rgb(") or std.ascii.startsWithIgnoreCase(color_text, "rgba(")))
            return error.UnsupportedValue;
        const solid = ColorCSSOM.paintSolidBackground(color_text, .{}) orelse return error.UnsupportedValue;
        if (!extended and (solid[0] != 0 or solid[1] != 0 or solid[2] != 0)) return error.UnsupportedValue;
        return .{ .exterior = .{ .x = x, .y = y, .blur = blur, .spread = spread, .color = .{ .r = solid[0], .g = solid[1], .b = solid[2], .a = solid[3] } } };
    }
    const x = try signedPixels((try tokens.next()) orelse return error.UnsupportedValue);
    const y = try signedPixels((try tokens.next()) orelse return error.UnsupportedValue);
    var token = (try tokens.next()) orelse return error.UnsupportedValue;
    var spread: u32 = 0;
    if (pixels(token, true)) |blur| {
        if (blur != 0) return error.UnsupportedValue;
        token = (try tokens.next()) orelse return error.UnsupportedValue;
        if (pixels(token, true)) |distance| {
            spread = distance;
            token = (try tokens.next()) orelse return error.UnsupportedValue;
        } else |_| {}
    } else |_| {}
    if ((try tokens.next()) != null) return error.UnsupportedValue;
    const color = parseColor(token) catch blk: {
        const c = ColorCSSOM.paintSolidBackground(token, .{}) orelse return error.UnsupportedValue;
        break :blk Color{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
    };
    return .{ .inset = .{ .spread = spread, .x = x, .y = y, .color = color } };
}

fn containsCurrentColor(raw: []const u8) bool {
    const word = "currentcolor";
    if (raw.len < word.len) return false;
    for (0..raw.len - word.len + 1) |start| {
        if (std.ascii.eqlIgnoreCase(raw[start..][0..word.len], word)) return true;
    }
    return false;
}

/// Compact a resolved list only when each elided shadow is proven to be
/// zero-alpha and all of its geometry is understood. Layer order cannot
/// matter once there is at most one nontransparent, zero-blur inset layer.
fn compactInsetShadowStack(raw: []const u8) ParseError!BoxShadow {
    if (std.mem.indexOfScalar(u8, raw, ',') == null or
        std.mem.indexOfAny(u8, raw, "\\\"'") != null or
        std.mem.indexOf(u8, raw, "/*") != null) return error.UnsupportedValue;
    var begin: usize = 0;
    var depth: usize = 0;
    var count: u8 = 0;
    var winner: BoxShadow = .none;
    for (0..raw.len + 1) |i| {
        if (i == raw.len or (raw[i] == ',' and depth == 0)) {
            if (depth != 0 or count == 8) return error.UnsupportedValue;
            count += 1;
            const layer = std.mem.trim(u8, raw[begin..i], " \t\r\n\x0c");
            begin = i + 1;
            var tokens: Visual.Tokens = .{ .raw = layer };
            const first = (try tokens.next()) orelse return error.UnsupportedValue;
            if (std.ascii.eqlIgnoreCase(first, "inset")) {
                var words = tokens;
                const x = try signedPixels((try words.next()) orelse return error.UnsupportedValue);
                const y = try signedPixels((try words.next()) orelse return error.UnsupportedValue);
                if (x != 0 or y != 0) return error.UnsupportedValue;
                const blur = try pixels((try words.next()) orelse return error.UnsupportedValue, true);
                const spread = try pixels((try words.next()) orelse return error.UnsupportedValue, true);
                if (blur != 0 or spread > 16) return error.UnsupportedValue;
                const ink = (try words.next()) orelse return error.UnsupportedValue;
                // Leave relative/current/system color and any alternate
                // perceptual mapping on the original strict path.
                if (containsCurrentColor(ink) or
                    std.ascii.startsWithIgnoreCase(ink, "light-dark(")) return error.UnsupportedValue;
                if (try words.next() != null) return error.UnsupportedValue;
                const inset = (try boxShadow(layer, true)).inset;
                // Do not confuse quantization to alpha byte zero with
                // transparent syntax. Only the explicit exterior zero
                // placeholders below may be elided.
                if (inset.color.a == 0 or winner != .none) return error.UnsupportedValue;
                winner = .{ .inset = inset };
            } else {
                if (try signedPixels(first) != 0 or
                    try signedPixels((try tokens.next()) orelse return error.UnsupportedValue) != 0) return error.UnsupportedValue;
                const explicit = (try tokens.next()) orelse return error.UnsupportedValue;
                if (try tokens.next() != null) return error.UnsupportedValue;
                // Explicit transparent names/hex only; no RGBA channel
                // quantization may be used as proof of full transparency.
                const alpha_zero = std.ascii.eqlIgnoreCase(explicit, "transparent") or
                    (explicit.len == 5 and explicit[0] == '#' and explicit[4] == '0') or
                    (explicit.len == 9 and explicit[0] == '#' and std.mem.eql(u8, explicit[7..], "00"));
                if (!alpha_zero)
                    return error.UnsupportedValue;
                if (explicit[0] == '#') for (explicit[1..]) |digit| {
                    if (!std.ascii.isHex(digit)) return error.UnsupportedValue;
                };
            }
            continue;
        }
        switch (raw[i]) {
            '(' => {
                depth += 1;
                if (depth > 8) return error.UnsupportedValue;
            },
            ')' => {
                if (depth == 0) return error.UnsupportedValue;
                depth -= 1;
            },
            else => {},
        }
    }
    if (count < 2) return error.UnsupportedValue;
    return winner;
}

fn pixels(value: []const u8, allow_zero: bool) ParseError!u32 {
    if (allow_zero and std.mem.eql(u8, value, "0")) return 0;
    if (value.len < 3 or !std.ascii.eqlIgnoreCase(value[value.len - 2 ..], "px")) return error.UnsupportedValue;
    const digits = value[0 .. value.len - 2];
    for (digits) |c| if (!std.ascii.isDigit(c)) return error.UnsupportedValue;
    const n = std.fmt.parseInt(u32, digits, 10) catch return error.UnsupportedValue;
    if ((!allow_zero and n == 0) or n > 32768) return error.UnsupportedValue;
    return n;
}

fn widthValue(value: []const u8) ParseError!Width {
    const percent = value.len >= 2 and value[value.len - 1] == '%';
    if (!percent and (value.len < 3 or !std.ascii.eqlIgnoreCase(value[value.len - 2 ..], "px")))
        return .{ .px = try pixels(value, true) };
    const number = value[0 .. value.len - @as(usize, if (percent) 1 else 2)];
    if (std.mem.indexOfScalar(u8, number, '.')) |dot| {
        const places = number.len - dot - 1;
        if (places > 0 and places <= 12 and dot <= 5) {
            var significand: u64 = 0;
            var divisor: u64 = 1;
            const decimal: ?DecimalWidth = parse: {
                for (number, 0..) |c, i| {
                    if (i == dot) continue;
                    if (!std.ascii.isDigit(c)) break :parse null;
                    significand = significand * 10 + (c - '0');
                    if (i > dot) divisor *= 10;
                }
                if (significand > 32768 * divisor) break :parse null;
                if (significand % divisor == 0) break :parse null;
                break :parse .{ .significand = significand, .scale = @intCast(places) };
            };
            if (decimal) |d| return if (percent) .{ .fractional_percent = d } else .{ .fractional_px = d };
        }
    }
    if (!percent) return .{ .px = try pixels(value, true) };
    const numeric = font.number(number) orelse return error.UnsupportedValue;
    if (numeric < 0 or numeric > 32768 or numeric != @floor(numeric)) return error.UnsupportedValue;
    return .{ .percent = @intFromFloat(numeric) };
}

fn signedPixels(value: []const u8) ParseError!i32 {
    const negative = value.len != 0 and value[0] == '-';
    const positive = value.len != 0 and value[0] == '+';
    const raw = if (negative or positive) value[1..] else value;
    const magnitude: i32 = @intCast(try pixels(raw, true));
    return if (negative) -magnitude else magnitude;
}

fn spacing(value: []const u8) ParseError![4][]const u8 {
    var tokens: @import("visual_values.zig").Tokens = .{ .raw = value };
    var sizes: [4][]const u8 = undefined;
    var count: usize = 0;
    while (try tokens.next()) |token| {
        if (count == sizes.len) return error.UnsupportedValue;
        sizes[count] = token;
        count += 1;
    }
    return switch (count) {
        1 => @splat(sizes[0]),
        2 => .{ sizes[0], sizes[1], sizes[0], sizes[1] },
        3 => .{ sizes[0], sizes[1], sizes[2], sizes[1] },
        4 => sizes,
        else => error.UnsupportedValue,
    };
}

fn contextualLengthMagnitude(value: []const u8) ?f64 {
    // Parsing a coefficient does not evaluate its metric. Callers can
    // reason about its sign or an exact zero without a basis; every
    // nonzero magnitude remains subject to that unit's real metric.
    for ([_][]const u8{
        "ex",    "rex",   "cap",   "rcap",  "ch",   "rch",  "ic",    "ric",   "lh",    "rlh",
        "vw",    "vh",    "vi",    "vb",    "vmin", "vmax", "svw",   "svh",   "svi",   "svb",
        "svmin", "svmax", "lvw",   "lvh",   "lvi",  "lvb",  "lvmin", "lvmax", "dvw",   "dvh",
        "dvi",   "dvb",   "dvmin", "dvmax", "cqw",  "cqh",  "cqi",   "cqb",   "cqmin", "cqmax",
    }) |unit| {
        if (value.len <= unit.len or !std.ascii.eqlIgnoreCase(value[value.len - unit.len ..], unit)) continue;
        if (font.number(value[0 .. value.len - unit.len])) |n| return n;
    }
    return null;
}

fn isKnownNegativeLength(value: []const u8) bool {
    if (font.parse(value)) |length| return length.magnitude < 0;
    return (contextualLengthMagnitude(value) orelse return false) < 0;
}

fn definitelyInvalidBoxSize(name: []const u8, value: []const u8) ParseError!bool {
    if (std.ascii.eqlIgnoreCase(name, "padding")) {
        if (isLineHeightWide(value)) return false;
        for (try spacing(value)) |part| {
            if (isKnownNegativeLength(part)) return true;
        }
        return false;
    }
    for ([_][]const u8{
        "width",       "height",        "min-width",      "min-height",   "max-width", "max-height",
        "padding-top", "padding-right", "padding-bottom", "padding-left",
    }) |candidate| {
        if (!std.ascii.eqlIgnoreCase(name, candidate)) continue;
        const single = LineHeight.singleToken(value) catch return false;
        return isKnownNegativeLength(single);
    }
    return false;
}

fn canonicalProperty(name: []const u8) []const u8 {
    if (std.ascii.eqlIgnoreCase(name, "word-wrap")) return "overflow-wrap";
    if (std.ascii.eqlIgnoreCase(name, "grid-gap")) return "gap";
    if (std.ascii.eqlIgnoreCase(name, "grid-row-gap")) return "row-gap";
    if (std.ascii.eqlIgnoreCase(name, "grid-column-gap")) return "column-gap";
    if (std.ascii.eqlIgnoreCase(name, "-webkit-appearance")) return "appearance";
    if (std.ascii.eqlIgnoreCase(name, "-webkit-box-sizing")) return "box-sizing";
    if (std.ascii.eqlIgnoreCase(name, "-webkit-background-size")) return "background-size";
    if (std.ascii.eqlIgnoreCase(name, "-webkit-box-decoration-break")) return "box-decoration-break";
    return name;
}

fn cssName(comptime field: []const u8) []const u8 {
    return comptime blk: {
        @setEvalBranchQuota(4096);
        var out: [field.len]u8 = undefined;
        for (field, 0..) |c, i| out[i] = if (c == '_') '-' else c;
        const fixed = out;
        break :blk &fixed;
    };
}

fn fieldIndex(comptime want: []const u8) usize {
    @setEvalBranchQuota(8192);
    inline for (style_fields, 0..) |field, i| {
        if (comptime std.mem.eql(u8, field, want)) return i;
    }
    unreachable;
}

pub const DeclarationEvidence = enum { supported, rejected, unproven };

/// These registered grammars defer value validation when a syntactically
/// valid var() is present. Grid expansion, filter evaluation, and concrete
/// value grammar are not supplied by this comparison-only query evidence.
pub fn deferredComparisonQuery(raw: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, raw, ':') orelse return false;
    const property = trim(raw[0..colon]);
    if (!std.ascii.eqlIgnoreCase(property, "backdrop-filter") and
        !std.ascii.eqlIgnoreCase(property, "grid")) return false;
    const inspected = @import("conditional_value.zig").inspect(trim(raw[colon + 1 ..])) catch return false;
    return inspected.has_var;
}

/// A false from the bounded cascade can mean "valid but not implemented".
/// Never let that flip a certified @supports not() branch. The specified
/// grammar has a separate invalid/unsupported distinction.
pub fn declarationEvidence(raw: []const u8) DeclarationEvidence {
    if (supportsDeclaration(raw)) return .supported;
    const sep = std.mem.indexOfScalar(u8, raw, ':') orelse return .unproven;
    const name = canonicalProperty(trim(raw[0..sep]));
    const value = trim(raw[sep + 1 ..]);
    const inspected = @import("conditional_value.zig").inspect(value) catch return .unproven;
    if (inspected.has_var) return .unproven;
    const bang = declarationImportantAt(value) catch return .unproven;
    const plain = if (bang) |i| trim(value[0..i]) else value;
    if (Visual.property(name)) |property| if (definitelyInvalidBorder(property, plain)) return .rejected;
    if (std.ascii.eqlIgnoreCase(name, "box-shadow") and invalidNoneShadowList(plain)) return .rejected;
    return switch (@import("cssom_values.zig").specified(name, plain)) {
        .valid => .supported,
        .invalid => .rejected,
        .unsupported => .unproven,
    };
}

/// CSS conditional queries distinguish syntactic acceptance of a declaration
/// containing var() from whether the bounded layout engine can use a value.
pub fn supportsDeclaration(raw: []const u8) bool {
    const sep = std.mem.indexOfScalar(u8, raw, ':') orelse return false;
    const name = canonicalProperty(trim(raw[0..sep]));
    // Usage proof below is not general conditional-query support.
    if (std.ascii.eqlIgnoreCase(name, "word-break")) return false;
    if (chromiumUnrecognizedTextDecoration(name)) return false;
    // Preserve feature-query behavior of the general profile. This
    // grammar is not a blanket renderer capability.
    if (std.mem.eql(u8, name, "width") or std.mem.eql(u8, name, "min-width") or std.mem.eql(u8, name, "max-width")) {
        const raw_value = trim(raw[sep + 1 ..]);
        const bang = declarationImportantAt(raw_value) catch return false;
        const value = if (bang) |i| trim(raw_value[0..i]) else raw_value;
        if (widthValue(value)) |width| switch (width) {
            .fractional_px, .fractional_percent, .ordinary_affine => return false,
            else => {},
        } else |_| {}
    }
    if (std.ascii.eqlIgnoreCase(name, "box-shadow")) return false;
    // Typed table roles are available to a proved table formatter, not
    // a blanket capability claim for the existing layout profiles.
    if (std.ascii.eqlIgnoreCase(name, "display")) {
        const raw_value = trim(raw[sep + 1 ..]);
        const bang = declarationImportantAt(raw_value) catch return false;
        const value = if (bang) |i| trim(raw_value[0..i]) else raw_value;
        if (renderDisplay(value)) |display| {
            if (display.tableRole() != null) return false;
        } else |_| {}
    }
    if (std.ascii.eqlIgnoreCase(name, "padding")) {
        const form = @import("conditional_value.zig").inspect(trim(raw[sep + 1 ..])) catch return false;
        if (form.has_var) return false;
    }
    if (std.ascii.eqlIgnoreCase(name, "container-type")) return false;
    if (std.ascii.eqlIgnoreCase(name, "font")) {
        _ = FontShorthand.parse(trim(raw[sep + 1 ..])) catch return false;
        return true;
    }
    const syntax = @import("conditional_value.zig").inspect(raw[sep + 1 ..]) catch return false;
    if (vars.isName(name)) return true;
    if (!syntax.has_var and (definitelyInvalidBoxSize(name, trim(raw[sep + 1 ..])) catch return false)) return false;
    if (!syntax.has_var) if (Visual.property(name)) |property| {
        const raw_value = trim(raw[sep + 1 ..]);
        const bang = declarationImportantAt(raw_value) catch return false;
        if (definitelyInvalidBorder(property, if (bang) |i| trim(raw_value[0..i]) else raw_value)) return false;
    };
    if (!syntax.has_var and std.mem.eql(u8, name, "flex")) {
        const raw_value = trim(raw[sep + 1 ..]);
        const important = declarationImportantAt(raw_value) catch return false;
        if (Flex.invalidUnitlessBasis(if (important) |i| trim(raw_value[0..i]) else raw_value)) return false;
    }
    if (staticIdentity(name, false) != null) return false; // An inert/held rendering property is not a general capability.
    if (syntax.has_var) {
        if (Visual.property(name) != null or std.ascii.eqlIgnoreCase(name, "text-decoration") or
            std.ascii.eqlIgnoreCase(name, "flex-flow") or std.ascii.eqlIgnoreCase(name, "gap") or std.ascii.eqlIgnoreCase(name, "columns") or std.ascii.eqlIgnoreCase(name, "column-rule") or
            std.ascii.eqlIgnoreCase(name, "overflow")) return true;
        // Keep the set of known properties honest, even when value grammar is deferred.
        if (std.ascii.eqlIgnoreCase(name, "background") or std.ascii.eqlIgnoreCase(name, "padding") or
            std.ascii.eqlIgnoreCase(name, "margin") or std.ascii.eqlIgnoreCase(name, "all")) return true;
        inline for (style_fields) |field| {
            if (std.ascii.eqlIgnoreCase(name, comptime cssName(field))) return true;
        }
        return false;
    }
    if (std.ascii.eqlIgnoreCase(name, "overflow-wrap")) {
        const value = trim(raw[sep + 1 ..]);
        if (!isLineHeightWide(value)) _ = parseLonghand("overflow_wrap", value) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "opacity")) {
        const value = trim(raw[sep + 1 ..]);
        if (!isLineHeightWide(value)) _ = Visual.opacity(value) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "text-decoration") or std.ascii.eqlIgnoreCase(name, "text-decoration-line")) {
        _ = parseDecoration(trim(raw[sep + 1 ..]), std.ascii.eqlIgnoreCase(name, "text-decoration")) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "color") or std.ascii.eqlIgnoreCase(name, "background") or std.ascii.eqlIgnoreCase(name, "background-color")) {
        const value = trim(raw[sep + 1 ..]);
        if (ColorCSSOM.isPaintFunction(value)) return ColorCSSOM.specified(value) == .valid;
        if (@import("rgb.zig").analyze(value)) |result| return result == .opaque_rgb or
            (result == .translucent and (std.ascii.eqlIgnoreCase(name, "background") or std.ascii.eqlIgnoreCase(name, "background-color")));
    }
    if (std.ascii.eqlIgnoreCase(name, "font-size")) {
        const value = trim(raw[sep + 1 ..]);
        if (std.ascii.eqlIgnoreCase(value, "medium") or std.ascii.eqlIgnoreCase(value, "inherit") or
            std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) return true;
        _ = font.parseFontSizeWithLineUnits(value, .syntax) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "font-weight")) {
        _ = TextStyle.parseWeight(trim(raw[sep + 1 ..])) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "direction")) {
        const value = trim(raw[sep + 1 ..]);
        if (!isLineHeightWide(value)) _ = parseLonghand("direction", value) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "text-align-last")) {
        const value = trim(raw[sep + 1 ..]);
        if (!isLineHeightWide(value)) _ = parseLonghand("text_align_last", value) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "text-align")) {
        _ = TextStyle.parseAlign(trim(raw[sep + 1 ..])) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "font-family")) {
        _ = FontFamily.parse(trim(raw[sep + 1 ..])) catch return false;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "line-height")) {
        const value = LineHeight.singleToken(trim(raw[sep + 1 ..])) catch return false;
        if (isLineHeightWide(value)) return true;
        _ = LineHeight.parse(value) catch return false;
        return true;
    }
    _ = parseDeclarations(raw) catch return false;
    return true;
}

const corner_fields = .{ "border_top_left_radius", "border_top_right_radius", "border_bottom_right_radius", "border_bottom_left_radius" };
fn cornerIndex(comptime field: []const u8) ?usize {
    inline for (corner_fields, 0..) |n, i| if (std.mem.eql(u8, field, n)) return i;
    return null;
}
fn isScopedPaint(comptime field: []const u8) bool {
    return cornerIndex(field) != null or std.mem.eql(u8, field, "background_clip") or std.mem.eql(u8, field, "background_attachment");
}
fn scrollbarField(comptime field: []const u8) bool {
    return std.mem.eql(u8, field, "scrollbar_width") or std.mem.eql(u8, field, "scrollbar_gutter") or
        std.mem.eql(u8, field, "scrollbar_color");
}

fn initialLonghand(comptime field: []const u8) @FieldType(Style, field) {
    if (comptime @FieldType(Style, field) == ?UnderlineLength) return .auto;
    if (comptime @FieldType(Style, field) == ?FontLigatures or @FieldType(Style, field) == ?FontVariations) return .normal;
    if (comptime @FieldType(Style, field) == ?FontFeatures) return .{};
    if (comptime @FieldType(Style, field) == ?FontNumeric) return .normal;
    if (comptime @FieldType(Style, field) == ?TabSize) return .{ .space_multiple = 8 };
    if (comptime std.mem.eql(u8, field, "color")) return .{ .r = 0, .g = 0, .b = 0 };
    if (comptime @FieldType(Style, field) == ?Filter or @FieldType(Style, field) == ?BackdropFilter) return .none;
    if (comptime @FieldType(Style, field) == ?TransformOrigin.Value) return TransformOrigin.Value.center;
    if (comptime @FieldType(Style, field) == ?SvgMaskType) return .luminance;
    if (comptime @FieldType(Style, field) == ?SvgMaskMode) return .match_source;
    if (comptime @FieldType(Style, field) == ?Clip) return .auto;
    if (comptime @FieldType(Style, field) == ?ClipPath) return .none;
    if (comptime @FieldType(Style, field) == ?Isolation) return .auto;
    if (comptime @FieldType(Style, field) == ?SvgFill) return if (std.mem.eql(u8, field, "stroke")) .none else .{ .rgb = .{ .r = 0, .g = 0, .b = 0 } };
    if (comptime @FieldType(Style, field) == ?SvgStrokeWidth) return .{ .scalar = 1 };
    if (comptime @FieldType(Style, field) == ?TextDecorationColor) return .current_color;
    if (comptime std.mem.eql(u8, field, "white_space") or std.mem.eql(u8, field, "overflow_wrap") or std.mem.eql(u8, field, "word_break")) return .normal;
    if (comptime std.mem.eql(u8, field, "text_align_last") or std.mem.eql(u8, field, "text_wrap_style")) return .auto;
    if (comptime @FieldType(Style, field) == ?TextWrapMode) return .wrap;
    if (comptime std.mem.eql(u8, field, "text_box_trim")) return .none;
    if (comptime std.mem.eql(u8, field, "box_decoration_break")) return .slice;
    if (comptime std.mem.eql(u8, field, "text_box_edge")) return .{};
    if (comptime std.mem.eql(u8, field, "overflow_clip_margin")) return .{};
    if (comptime std.mem.eql(u8, field, "text_overflow")) return .clip;
    if (comptime std.mem.eql(u8, field, "text_indent")) return 0;
    if (comptime std.mem.eql(u8, field, "animation_effect")) return .none;
    if (comptime std.mem.eql(u8, field, "animation_delay") or std.mem.eql(u8, field, "animation_duration")) return .{};
    if (comptime std.mem.eql(u8, field, "animation_play")) return .running;
    if (comptime std.mem.eql(u8, field, "initial_animation")) return "";
    if (comptime std.mem.eql(u8, field, "letter_spacing") or std.mem.eql(u8, field, "scroll_margin_top")) return 0;
    if (comptime std.mem.eql(u8, field, "direction")) return .ltr;
    if (comptime @FieldType(Style, field) == ?Overflow) return .visible;
    if (comptime std.mem.eql(u8, field, "content")) return .suppressed;
    if (comptime std.mem.eql(u8, field, "text_transform")) return .none;
    if (comptime isOffset(field)) return .auto;
    if (comptime @FieldType(Style, field) == ?Height) return if (std.mem.eql(u8, field, "max_height")) .none else .auto;
    if (comptime @FieldType(Style, field) == ?ListStyle) return .disc;
    if (comptime @FieldType(Style, field) == ?ListStylePosition) return .outside;
    if (comptime @FieldType(Style, field) == ?Grid.List or @FieldType(Style, field) == ?Grid.Areas) return .{};
    if (comptime @FieldType(Style, field) == ?Grid.Flow) return .row;
    if (comptime @FieldType(Style, field) == ?MarginLength) return .{ .px = 0 };
    if (comptime std.mem.eql(u8, field, "font_size")) return font.initial_px;
    if (comptime std.mem.eql(u8, field, "flex_direction")) return .row;
    if (comptime std.mem.eql(u8, field, "flex_wrap")) return .nowrap;
    if (comptime std.mem.eql(u8, field, "justify_items")) return .normal;
    if (comptime std.mem.eql(u8, field, "justify_content") or std.mem.eql(u8, field, "align_items") or std.mem.eql(u8, field, "align_content")) return .normal;
    if (comptime std.mem.eql(u8, field, "flex_basis") or std.mem.eql(u8, field, "align_self") or std.mem.eql(u8, field, "justify_self")) return .auto;
    if (comptime std.mem.eql(u8, field, "flex_grow") or std.mem.eql(u8, field, "order")) return 0;
    if (comptime std.mem.eql(u8, field, "flex_shrink")) return 1;
    if (comptime @FieldType(Style, field) == ?Float or @FieldType(Style, field) == ?Clear) return .none;
    if (comptime @FieldType(Style, field) == ?Columns.Gap) return .normal;
    if (comptime @FieldType(Style, field) == ?Columns.Count or @FieldType(Style, field) == ?Columns.Width or @FieldType(Style, field) == ?Columns.Break) return .auto;
    if (comptime @FieldType(Style, field) == ?Columns.Fill) return .balance;
    if (comptime @FieldType(Style, field) == ?Columns.Span) return .none;
    if (comptime @FieldType(Style, field) == ?Columns.LineCount) return .{ .count = 2 };
    if (comptime isGapRuleComponent(field, "width")) return 3;
    if (comptime isGapRuleComponent(field, "style")) return .none;
    if (comptime isGapRuleComponent(field, "color")) return .{ .color = .current_color };
    if (comptime @FieldType(Style, field) == ?GapRuleOrder) return .row_over_column;
    if (comptime isGap(field)) return 0;
    if (comptime cornerIndex(field) != null) return .{};
    if (comptime std.mem.eql(u8, field, "pointer_events") or std.mem.eql(u8, field, "cursor")) return .auto;
    if (comptime std.mem.eql(u8, field, "appearance")) return .none;
    if (comptime std.mem.eql(u8, field, "box_sizing")) return .content_box;
    if (comptime std.mem.eql(u8, field, "container_type")) return .normal;
    if (comptime std.mem.eql(u8, field, "contain")) return .{};
    if (comptime std.mem.eql(u8, field, "content_visibility")) return .visible;
    if (comptime (std.mem.eql(u8, field, "contain_intrinsic_height") or std.mem.eql(u8, field, "contain_intrinsic_width"))) return .{};
    if (comptime std.mem.eql(u8, field, "background_clip")) return .border_box;
    if (comptime std.mem.eql(u8, field, "background_attachment")) return .scroll;
    if (comptime std.mem.eql(u8, field, "transform") or std.mem.eql(u8, field, "translate")) return .{};
    if (comptime std.mem.eql(u8, field, "scale")) return .none;
    if (comptime std.mem.eql(u8, field, "touch_action") or scrollbarField(field)) return .auto;
    return null;
}

// Admit CSS Text shorthand spellings only when their used mode already
// exists in layout. In particular preserve-breaks + nowrap is distinct
// from pre, and white-space-trim has no represented rendering semantics.
fn renderWhiteSpace(value: []const u8) ParseError!WhiteSpace {
    if (keyword(value, WhiteSpace, &.{
        .{ "normal", .normal },     .{ "nowrap", .nowrap },             .{ "pre", .pre }, .{ "pre-wrap", .pre_wrap },
        .{ "pre-line", .pre_line }, .{ "break-spaces", .break_spaces },
    })) |old| return old else |_| {}
    const Collapse = enum { collapse, preserve, preserve_breaks, break_spaces };
    var collapse: ?Collapse = null;
    var wrap: ?bool = null;
    var tokens = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
    var count: usize = 0;
    while (tokens.next()) |part| {
        count += 1;
        if (count > 2) return error.UnsupportedValue;
        if (std.ascii.eqlIgnoreCase(part, "wrap") or std.ascii.eqlIgnoreCase(part, "nowrap")) {
            if (wrap != null) return error.UnsupportedValue;
            wrap = std.ascii.eqlIgnoreCase(part, "wrap");
        } else {
            if (collapse != null) return error.UnsupportedValue;
            collapse = try keyword(part, Collapse, &.{
                .{ "collapse", .collapse },               .{ "preserve", .preserve },
                .{ "preserve-breaks", .preserve_breaks }, .{ "break-spaces", .break_spaces },
            });
        }
    }
    if (count == 0) return error.UnsupportedValue;
    const wraps = wrap orelse true;
    return switch (collapse orelse .collapse) {
        .collapse => if (wraps) .normal else .nowrap,
        .preserve => if (wraps) .pre_wrap else .pre,
        .preserve_breaks => if (wraps) .pre_line else error.UnsupportedValue,
        .break_spaces => if (wraps) .break_spaces else error.UnsupportedValue,
    };
}

fn parseBackdropFilter(value: []const u8) ParseError!BackdropFilter {
    if (std.ascii.eqlIgnoreCase(value, "none")) return .none;
    var tokens: Visual.Tokens = .{ .raw = value };
    const blur = (try tokens.next()) orelse return error.UnsupportedValue;
    const saturation = (try tokens.next()) orelse return error.UnsupportedValue;
    if ((try tokens.next()) != null or blur.len <= 8 or saturation.len <= 10 or
        !std.ascii.startsWithIgnoreCase(blur, "blur(") or !std.ascii.endsWithIgnoreCase(blur, "px)") or
        !std.ascii.startsWithIgnoreCase(saturation, "saturate(") or !std.mem.endsWith(u8, saturation, ")"))
        return error.UnsupportedValue;
    const sigma = font.number(trim(blur[5 .. blur.len - 3])) orelse return error.UnsupportedValue;
    const amount = font.number(trim(saturation[9 .. saturation.len - 1])) orelse return error.UnsupportedValue;
    if (sigma < 0 or sigma > 32 or amount < 0 or amount > 4) return error.UnsupportedValue;
    return .{ .blur_saturate = .{ .sigma_px = @floatCast(sigma), .saturation = @floatCast(amount) } };
}
// Canonicalize only outer/inner display pairs with an existing typed
// rendering representation; valid but unsupported roles still refuse.
fn renderDisplay(value: []const u8) ParseError!Display {
    var tokens = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
    const first = tokens.next() orelse return error.UnsupportedValue;
    const second = tokens.next() orelse return keyword(first, Display, &.{
        .{ "block", .block },         .{ "inline", .inline_box },       .{ "inline-block", .inline_block }, .{ "none", .none },
        .{ "flex", .flex },           .{ "inline-flex", .inline_flex }, .{ "grid", .grid },                 .{ "inline-grid", .inline_grid },
        .{ "flow-root", .flow_root }, .{ "flow", .block },              .{ "table", .table },               .{ "inline-table", .inline_table },
        .{ "table-row", .table_row }, .{ "table-cell", .table_cell },
    });
    if (tokens.next() != null) return error.UnsupportedValue;
    const left = std.ascii.eqlIgnoreCase(first, "block") or std.ascii.eqlIgnoreCase(first, "inline");
    const outer = if (left) first else second;
    const inner = if (left) second else first;
    const inline_outer = std.ascii.eqlIgnoreCase(outer, "inline");
    if (!inline_outer and !std.ascii.eqlIgnoreCase(outer, "block")) return error.UnsupportedValue;
    if (std.ascii.eqlIgnoreCase(inner, "flow")) return if (inline_outer) .inline_box else .block;
    if (std.ascii.eqlIgnoreCase(inner, "flow-root")) return if (inline_outer) .inline_block else .flow_root;
    if (std.ascii.eqlIgnoreCase(inner, "flex")) return if (inline_outer) .inline_flex else .flex;
    if (std.ascii.eqlIgnoreCase(inner, "grid")) return if (inline_outer) .inline_grid else .grid;
    return error.UnsupportedValue;
}

fn parseLonghand(comptime field: []const u8, value: []const u8) ParseError!@typeInfo(@FieldType(Style, field)).optional.child {
    if (comptime @FieldType(Style, field) == ?SvgMaskMode)
        return keyword(value, SvgMaskMode, &.{ .{ "match-source", .match_source }, .{ "luminance", .luminance }, .{ "alpha", .alpha } });
    if (comptime @FieldType(Style, field) == ?SvgMaskType)
        return keyword(value, SvgMaskType, &.{ .{ "luminance", .luminance }, .{ "alpha", .alpha } });
    if (comptime @FieldType(Style, field) == ?BorderImageSource) {
        if (std.ascii.eqlIgnoreCase(value, "none")) return .none;
        return .{ .bands = BorderImageBands.parse(value) catch return error.UnsupportedValue };
    }
    if (comptime @FieldType(Style, field) == ?BorderImageSlice) {
        if (std.mem.eql(u8, value, "100%")) return .percent100;
        const n = font.number(value) orelse return error.UnsupportedValue;
        if (!std.math.isFinite(n) or n < 1 or n > 64 or @trunc(n) != n) return error.UnsupportedValue;
        return .{ .number = @intFromFloat(n) };
    }
    if (comptime std.mem.eql(u8, field, "object_fit")) return keyword(value, ObjectFit, &.{ .{ "fill", .fill }, .{ "cover", .cover }, .{ "contain", .contain } });
    if (comptime std.mem.eql(u8, field, "text_box_trim")) return textBoxTrim(value);
    if (comptime std.mem.eql(u8, field, "text_box_edge")) return textBoxEdge(value);
    if (comptime std.mem.eql(u8, field, "box_decoration_break")) return keyword(value, BoxDecorationBreak, &.{ .{ "slice", .slice }, .{ "clone", .clone } });
    if (comptime std.mem.eql(u8, field, "text_indent")) return signedPixels(value);
    if (comptime @FieldType(Style, field) == ?ClipPath) {
        if (std.ascii.eqlIgnoreCase(value, "none")) return .none;
        if (std.ascii.startsWithIgnoreCase(value, "polygon(")) {
            if (OrthogonalClip.Shape.parse(value)) |shape| return .{ .polygon = shape } else |_| {}
            _ = GroupPolygon.Shape.parse(value) catch return error.UnsupportedValue;
            return .{ .local_polygon = value };
        }
        if (value.len > 7 and std.ascii.startsWithIgnoreCase(value, "inset(") and value[value.len - 1] == ')' and
            std.mem.eql(u8, trim(value[6 .. value.len - 1]), "50%")) return .empty_border_box;
        return error.UnsupportedValue;
    }
    if (comptime @FieldType(Style, field) == ?UnderlineLength) {
        if (std.ascii.eqlIgnoreCase(value, "auto")) return .auto;
        const number = try signedPixels(value);
        const is_thickness = comptime std.mem.eql(u8, field, "text_decoration_thickness");
        if (number < (if (is_thickness) @as(i32, 1) else -32) or number > 32) return error.UnsupportedValue;
        return .{ .px = @intCast(number) };
    }
    if (comptime std.mem.eql(u8, field, "contain")) return Containment.parse(value);
    if (comptime std.mem.eql(u8, field, "content_visibility")) {
        if (std.ascii.eqlIgnoreCase(value, "visible")) return .visible;
        if (std.ascii.eqlIgnoreCase(value, "auto")) return .auto;
        if (std.ascii.eqlIgnoreCase(value, "hidden")) return .hidden;
        return error.UnsupportedValue;
    }
    if (comptime (std.mem.eql(u8, field, "contain_intrinsic_height") or std.mem.eql(u8, field, "contain_intrinsic_width"))) {
        var bits = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
        const first = bits.next() orelse return error.UnsupportedValue;
        const recalled = std.ascii.eqlIgnoreCase(first, "auto");
        const fallback = if (recalled) bits.next() orelse return error.UnsupportedValue else first;
        if (bits.next() != null) return error.UnsupportedValue;
        return .{ .remembered = recalled, .fallback_px = if (std.ascii.eqlIgnoreCase(fallback, "none")) null else try pixels(fallback, true) };
    }
    if (comptime @FieldType(Style, field) == ?TabSize) {
        // Number form only. Keep preserved-tab paint fail closed until run
        // layout models stops. No length stripping or unit reinterpretation.
        if (value.len == 0 or std.mem.indexOfAny(u8, value, "_xXpP") != null) return error.UnsupportedValue;
        const n = std.fmt.parseFloat(f64, value) catch return error.UnsupportedValue;
        if (!std.math.isFinite(n) or n < 0 or n > 1024) return error.UnsupportedValue;
        return .{ .space_multiple = n };
    }
    if (comptime std.mem.eql(u8, field, "text_overflow")) {
        if (std.ascii.eqlIgnoreCase(value, "clip")) return .clip;
        if (std.ascii.eqlIgnoreCase(value, "ellipsis")) return .ellipsis;
        return error.UnsupportedValue;
    }
    if (comptime std.mem.eql(u8, field, "caption_side")) {
        if (std.ascii.eqlIgnoreCase(value, "top") or std.ascii.eqlIgnoreCase(value, "initial")) return .top;
        if (std.ascii.eqlIgnoreCase(value, "bottom")) return .bottom;
        return error.UnsupportedValue;
    }
    if (comptime std.mem.eql(u8, field, "border_collapse")) {
        if (std.ascii.eqlIgnoreCase(value, "collapse")) return .collapse;
        if (std.ascii.eqlIgnoreCase(value, "separate") or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) return .separate;
        return error.UnsupportedValue;
    }
    if (comptime std.mem.eql(u8, field, "vertical_align")) {
        if (std.ascii.eqlIgnoreCase(value, "top")) return .top;
        if (std.ascii.eqlIgnoreCase(value, "bottom")) return .bottom;
        if (std.ascii.eqlIgnoreCase(value, "baseline") or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) return .baseline;
        if (std.ascii.eqlIgnoreCase(value, "middle")) return .middle;
        // Zero at any CSS length/percentage unit has no baseline displacement.
        const unsigned = if (value.len != 0 and (value[0] == '+' or value[0] == '-')) value[1..] else value;
        var end: usize = 0;
        while (end < unsigned.len and std.ascii.isDigit(unsigned[end])) : (end += 1) {}
        if (end == 0) return error.UnsupportedValue;
        const unit = unsigned[end..];
        const amount = std.fmt.parseInt(i32, value[0 .. value.len - unit.len], 10) catch return error.UnsupportedValue;
        if (amount == 0) {
            for ([_][]const u8{ "", "%", "px", "pt", "pc", "cm", "mm", "q", "in", "em", "ex", "ch", "rem", "lh", "rlh", "vw", "vh", "vmin", "vmax" }) |name|
                if (std.ascii.eqlIgnoreCase(unit, name)) return .baseline;
        }
        if (!std.ascii.eqlIgnoreCase(unit, "px") or amount < -256 or amount > 256) return error.UnsupportedValue;
        return .{ .px = amount };
    }
    if (comptime std.mem.eql(u8, field, "overflow_clip_margin"))
        return PassiveClipMargin.parse(value) catch return error.UnsupportedValue;
    const T = @typeInfo(@FieldType(Style, field)).optional.child;
    return switch (T) {
        TextTransform => try keyword(value, TextTransform, &.{ .{ "none", .none }, .{ "uppercase", .uppercase }, .{ "lowercase", .lowercase }, .{ "capitalize", .capitalize } }),
        Float => try keyword(value, Float, &.{ .{ "none", .none }, .{ "left", .left }, .{ "right", .right } }),
        Clear => try keyword(value, Clear, &.{ .{ "none", .none }, .{ "left", .left }, .{ "right", .right }, .{ "both", .both } }),
        Columns.Count => if (std.ascii.eqlIgnoreCase(value, "auto")) .auto else .{ .integer = try Columns.integer(value) },
        Columns.Width => if (std.ascii.eqlIgnoreCase(value, "auto")) .auto else error.UnsupportedValue,
        Columns.Gap => if (std.ascii.eqlIgnoreCase(value, "normal")) .normal else error.UnsupportedValue,
        Columns.Fill => try keyword(value, Columns.Fill, &.{ .{ "auto", .auto }, .{ "balance", .balance }, .{ "balance-all", .balance_all } }),
        Columns.Span => try keyword(value, Columns.Span, &.{ .{ "none", .none }, .{ "all", .all } }),
        Columns.Break => if (comptime std.mem.eql(u8, field, "break_inside"))
            try keyword(value, Columns.Break, &.{ .{ "auto", .auto }, .{ "avoid", .avoid }, .{ "avoid-column", .avoid_column } })
        else
            try keyword(value, Columns.Break, &.{ .{ "auto", .auto }, .{ "column", .column }, .{ "avoid", .avoid }, .{ "avoid-column", .avoid_column } }),
        Columns.LineCount => .{ .count = try Columns.integer(value) },
        BorderStyle => Visual.borderStyle(value) orelse error.UnsupportedValue,
        ColumnRuleColor => try parseBorderColor(value),
        GapRuleOrder => try keyword(value, GapRuleOrder, &.{ .{ "row-over-column", .row_over_column }, .{ "column-over-row", .column_over_row } }),
        TransformOrigin.Value => try TransformOrigin.Value.parse(value),
        cssom_values.ScaleFactors => cssom_values.computedScaleFactors(value, .{}) catch return error.UnsupportedValue,
        TouchAction.Value => TouchAction.Value.parse(value) catch return error.UnsupportedValue,
        Scrollbar.Width => Scrollbar.width(value) catch return error.UnsupportedValue,
        Scrollbar.Gutter => Scrollbar.gutter(value) catch return error.UnsupportedValue,
        Scrollbar.Material => Scrollbar.material(value, .{}) catch return error.UnsupportedValue,
        Translate.Value => if (comptime std.mem.eql(u8, field, "transform")) transform: {
            if (Translate.list(value)) |v| break :transform v else |_| {}
            if (AxisExchange.Transform.parse(value)) |v| break :transform v.typed() else |_| {}
            if (Translate.listWithPlanarRotation(value)) |v| break :transform v else |_| {}
            break :transform try DiagonalTransform.parse(value);
        } else try Translate.individual(value),
        PaintRadius.Pair => try PaintRadius.corner(value),
        ContainerType => try keyword(value, ContainerType, &.{ .{ "normal", .normal }, .{ "inline-size", .inline_size }, .{ "size", .size }, .{ "initial", .normal }, .{ "unset", .normal } }),
        Appearance => try keyword(value, Appearance, &.{ .{ "none", .none }, .{ "auto", .auto }, .{ "button", .button }, .{ "initial", .none }, .{ "unset", .none } }),
        Filter => filter: {
            if (std.ascii.eqlIgnoreCase(value, "none")) break :filter .none;
            if (OrderedDropShadow.parse(value)) |chain| {
                if (chain.len >= 2) break :filter .{ .ordered_drop_shadow = chain };
            } else |_| {}

            const parsed = PeelComposition.DropShadow.parse(value) catch return error.UnsupportedValue;
            if (parsed.x_64 == 0 and parsed.y_64 == 64 and parsed.blur_64 == 128 and parsed.alpha == 0.04 and
                std.meta.eql(parsed.rgb, [3]f64{ 0, 0, 0 })) break :filter .calibrated_svg_rect2;
            if (parsed.x_64 != 4 * 64 or parsed.y_64 != 6 * 64 or parsed.blur_64 != 10 * 64 or
                parsed.alpha != 0.16 or !std.meta.eql(parsed.rgb, [3]f64{ 0, 0, 0 })) return error.UnsupportedValue;
            break :filter .calibrated_peel10;
        },
        BackdropFilter => try parseBackdropFilter(value),
        TextDecorationColor => if (std.ascii.eqlIgnoreCase(value, "currentcolor")) .current_color else ink: {
            if (SvgLab.parse(value)) |lab| break :ink .{ .lab = lab };
            const basic = ColorCSSOM.paintSolidBackground(value, .{}) orelse return error.UnsupportedValue;
            // Contextual color functions/system colors require independent
            // used-color binding. Keep this lane to literal colors.
            if (ColorCSSOM.isPaintFunction(value) or SystemColor.lookup(value) != null) return error.UnsupportedValue;
            break :ink .{ .rgba = .{ .r = basic[0], .g = basic[1], .b = basic[2], .a = basic[3] } };
        },
        BackgroundClip => try keyword(value, BackgroundClip, &.{ .{ "border-box", .border_box }, .{ "padding-box", .padding_box }, .{ "content-box", .content_box } }),
        BackgroundAttachment => try keyword(value, BackgroundAttachment, &.{ .{ "scroll", .scroll }, .{ "fixed", .fixed }, .{ "local", .local } }),
        Overflow => try overflowValue(value),
        SvgStrokeWidth => try SvgStrokeWidth.parse(value),
        SvgFill => blk: {
            if (std.ascii.eqlIgnoreCase(value, "none")) break :blk .none;
            if (std.ascii.eqlIgnoreCase(value, "currentcolor")) break :blk .current_color;
            const c = ColorCSSOM.paintSolidBackground(value, .{}) orelse return error.UnsupportedValue;
            break :blk .{ .rgb = .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] } };
        },
        Clip => blk: {
            const authored = cssom_values.computeClipRect(value, null) catch return error.UnsupportedValue;
            var canonical = authored;
            if (std.mem.eql(u8, canonical.slice(), "auto")) break :blk .auto;
            if (!std.mem.eql(u8, canonical.slice(), "rect(0px, 0px, 0px, 0px)")) return error.UnsupportedValue;
            break :blk .empty_rect;
        },
        Position => try keyword(value, Position, &.{ .{ "static", .static }, .{ "relative", .relative }, .{ "absolute", .absolute }, .{ "sticky", .sticky }, .{ "fixed", .fixed } }),
        PaddingLength => blk: {
            if (!std.mem.endsWith(u8, value, "%")) break :blk .{ .px = try pixels(value, true) };
            const percent = font.number(value[0 .. value.len - 1]) orelse return error.UnsupportedValue;
            if (percent < 0 or percent > 32768) return error.UnsupportedValue;
            break :blk .{ .percent = percent };
        },
        MarginLength => if (std.ascii.eqlIgnoreCase(value, "auto"))
            .auto
        else if (std.mem.endsWith(u8, value, "%")) blk: {
            const percent = std.fmt.parseInt(i32, value[0 .. value.len - 1], 10) catch return error.UnsupportedValue;
            if (@abs(percent) > 32768) return error.UnsupportedValue;
            break :blk .{ .percent = percent };
        } else .{ .px = try signedPixels(value) },
        Offset => if (std.ascii.eqlIgnoreCase(value, "auto"))
            .auto
        else if (std.mem.endsWith(u8, value, "%"))
            .{ .percent = std.fmt.parseInt(i32, value[0 .. value.len - 1], 10) catch return error.UnsupportedValue }
        else
            .{ .px = try signedPixels(value) },
        Stack => if (std.ascii.eqlIgnoreCase(value, "auto")) .auto else .{ .level = std.fmt.parseInt(i32, value, 10) catch return error.UnsupportedValue },
        JustifyItems => try keyword(value, JustifyItems, &.{ .{ "normal", .normal }, .{ "stretch", .stretch }, .{ "start", .start }, .{ "center", .center }, .{ "end", .end } }),
        Isolation => try keyword(value, Isolation, &.{ .{ "auto", .auto }, .{ "isolate", .isolate } }),
        MixBlendMode => try keyword(value, MixBlendMode, &.{ .{ "normal", .normal }, .{ "multiply", .multiply }, .{ "luminosity", .luminosity } }),
        Display => try renderDisplay(value),
        OverflowWrap => try keyword(value, OverflowWrap, &.{
            .{ "normal", .normal }, .{ "anywhere", .anywhere }, .{ "break-word", .break_word },
        }),
        WordBreak => try keyword(LineHeight.singleToken(value) catch return error.UnsupportedValue, WordBreak, &.{
            .{ "normal", .normal }, .{ "break-all", .break_all }, .{ "break-word", .break_word },
        }),
        Direction => try keyword(LineHeight.singleToken(value) catch return error.UnsupportedValue, Direction, &.{ .{ "ltr", .ltr }, .{ "rtl", .rtl } }),
        TextAlignLast => try keyword(LineHeight.singleToken(value) catch return error.UnsupportedValue, TextAlignLast, &.{
            .{ "auto", .auto },   .{ "start", .start },   .{ "end", .end },         .{ "left", .left },
            .{ "right", .right }, .{ "center", .center }, .{ "justify", .justify },
        }),
        WhiteSpace => try renderWhiteSpace(value),
        Color => if (comptime std.mem.eql(u8, field, "background_color")) blk: {
            if (parseColor(value)) |old| break :blk old else |err| {
                const c = ColorCSSOM.paintSolidBackground(value, .{}) orelse return err;
                break :blk .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
            }
        } else if (comptime std.mem.eql(u8, field, "color")) blk: {
            if (parseColor(value)) |old| break :blk old else |err| {
                // Four/eight CSS hex digits carry an exact byte alpha, unlike
                // generic functional colors whose used-value proof is separate.
                if ((value.len == 5 or value.len == 9) and value[0] == '#') {
                    for (value[1..]) |digit| if (!std.ascii.isHex(digit)) return err;
                    const n: usize = if (value.len == 5) 1 else 2;
                    var bytes: [4]u8 = undefined;
                    for (&bytes, 0..) |*byte, i| {
                        const start = 1 + i * n;
                        const parsed = std.fmt.parseInt(u8, value[start .. start + n], 16) catch unreachable;
                        byte.* = if (n == 1) parsed * 17 else parsed;
                    }
                    break :blk .{ .r = bytes[0], .g = bytes[1], .b = bytes[2], .a = bytes[3] };
                }
                break :blk invisibleText(value, .{}) orelse return err;
            }
        } else try parseColor(value),
        ColorScheme.Scheme, LineHeight.Computed, FontFamily.Computed, TextAlign, TextDecorationLine => unreachable,
        Grid.List => if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            .{}
        else if (comptime std.mem.eql(u8, field, "grid_auto_columns") or std.mem.eql(u8, field, "grid_auto_rows"))
            try Grid.List.autoTracks(value)
        else
            try Grid.List.parse(value),
        Grid.Areas => try Grid.Areas.parse(value),
        Grid.Flow => if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) .row else try Grid.Flow.parse(value),
        Grid.Line => try Grid.Line.parse(value),
        GeneratedContent => @import("generated_content.zig").parse(value) orelse error.UnsupportedValue,
        FlexDirection, FlexWrap, JustifyContent, AlignItems, AlignSelf => Flex.word(T, value) orelse error.UnsupportedValue,
        BoxShadow => try boxShadow(value, false),
        Outline.Length => try Outline.Length.parse(value, comptime std.mem.eql(u8, field, "outline_offset")),
        Outline.Stroke => Outline.Stroke.parse(value) orelse error.InvalidSyntax,
        Visibility => keyword(value, Visibility, &.{ .{ "visible", .visible }, .{ "hidden", .hidden }, .{ "collapse", .collapse } }) catch error.InvalidSyntax,
        CursorKeyword => switch (CursorValue.parse(value) catch return error.UnsupportedValue) {
            .keyword => |cursor| cursor,
            else => return error.UnsupportedValue,
        },
        PointerEvents => try keyword(value, PointerEvents, &.{ .{ "auto", .auto }, .{ "none", .none } }),
        FontFeatures => try FontFeatures.parse(value),
        FontNumeric => try keyword(LineHeight.singleToken(value) catch return error.UnsupportedValue, FontNumeric, &.{ .{ "normal", .normal }, .{ "tabular-nums", .tabular } }),
        FontVariations => try keyword(value, FontVariations, &.{.{ "normal", .normal }}),
        FontLigatures => try keyword(value, FontLigatures, &.{ .{ "normal", .normal }, .{ "none", .none } }),
        TextWrapMode => try keyword(value, TextWrapMode, &.{ .{ "wrap", .wrap }, .{ "nowrap", .nowrap } }),
        TextWrapStyle => try keyword(value, TextWrapStyle, &.{ .{ "auto", .auto }, .{ "balance", .balance } }),
        ListStyle => try keyword(value, ListStyle, &.{ .{ "none", .none }, .{ "disc", .disc }, .{ "circle", .circle }, .{ "decimal", .decimal }, .{ "square", .square } }),
        ListStylePosition => try keyword(value, ListStylePosition, &.{ .{ "outside", .outside }, .{ "inside", .inside } }),
        BoxSizing => try keyword(value, BoxSizing, &.{
            .{ "content-box", .content_box }, .{ "border-box", .border_box },
            .{ "initial", .content_box },     .{ "unset", .content_box },
        }),
        Width => blk: {
            if (std.ascii.eqlIgnoreCase(value, "stretch")) break :blk .stretch;
            if (comptime std.mem.eql(u8, field, "width")) {
                if (std.ascii.eqlIgnoreCase(value, "min-content")) break :blk .min_content;
                if (std.ascii.eqlIgnoreCase(value, "max-content")) break :blk .max_content;
                if (std.ascii.eqlIgnoreCase(value, "fit-content")) break :blk .fit_content;
            }
            break :blk try widthValue(value);
        },
        AspectRatio => @import("aspect_ratio.zig").parse(value) catch return error.UnsupportedValue,
        Height => blk: {
            if (std.ascii.eqlIgnoreCase(value, "stretch")) break :blk .stretch;
            const max = comptime std.mem.eql(u8, field, "max_height");
            if (std.ascii.eqlIgnoreCase(value, "auto")) {
                if (max) return error.UnsupportedValue;
                break :blk .auto;
            }
            if (std.ascii.eqlIgnoreCase(value, "none")) {
                if (!max) return error.UnsupportedValue;
                break :blk .none;
            }
            break :blk switch (try widthValue(value)) {
                .px => |px| .{ .px = px },
                .percent => |percent| .{ .percent = percent },
                .fractional_px, .fractional_percent, .ordinary_affine => return error.UnsupportedValue,
                .min_content, .max_content, .fit_content, .stretch => unreachable,
            };
        },
        FlexBasis => try Flex.basisValue(value),
        f64 => blk: {
            if (comptime std.mem.eql(u8, field, "flex_grow") or std.mem.eql(u8, field, "flex_shrink"))
                break :blk try Flex.factor(value);
            if (std.ascii.eqlIgnoreCase(value, "medium")) break :blk font.initial_px;
            break :blk error.UnsupportedValue;
        },
        i32 => if (comptime std.mem.eql(u8, field, "order"))
            std.fmt.parseInt(i32, value, 10) catch error.UnsupportedValue
        else
            try signedPixels(value),
        u32 => try pixels(value, true),
        else => unreachable,
    };
}

const LineOwner = struct {
    computed: ?LineHeight.Computed = null,
    basis: font.LineUnits = .{},
};

fn lineRootInAncestry(element: Element, ancestors: []const Element, generated: bool) bool {
    if (generated and element.root and ancestors.len == 0) return true;
    if (ancestors.len == 0) return false;
    return ancestors[ancestors.len - 1].root;
}

const missing_line_units: font.LineUnits = .{};
fn winningLineScope(owner: ?*const LineOwner) font.LineUnits.Scope {
    return .{ .winning = if (owner) |o| &o.basis else &missing_line_units };
}

const FontBases = struct { em: f64, rem: f64, lines: ?*const LineOwner = null, viewport: ?FontViewport = null, font_zero: ?FontZeroMeasure = null, ahem_x_height: ?AhemXHeight = null, family: ?FontFamily.Computed = null, weight: f64 = 400, border_device_snap_1x: bool = false, retain_generated_inline_margin: bool = false, retain_positive_block_margin: bool = false, archive_local_translation: bool = false, ordinary_inline_math: ?*InlineMathStore = null, stock_legacy_rgba_foreground: bool = false, foreground_only: ?*?ColorCSSOM.WideInk = null, direct_vector_fill: bool = false, gradient_allocator: ?std.mem.Allocator = null };

fn isGap(comptime field: []const u8) bool {
    return std.mem.eql(u8, field, "row_gap") or std.mem.eql(u8, field, "column_gap");
}

fn isFragmentLineCount(comptime field: []const u8) bool {
    return @FieldType(Style, field) == ?Columns.LineCount;
}

fn isMulticol(comptime field: []const u8) bool {
    const T = @typeInfo(@FieldType(Style, field)).optional.child;
    return T == Columns.Count or T == Columns.Width or T == Columns.Fill or T == Columns.Span or T == Columns.Break or T == Columns.LineCount or
        T == GapRuleOrder or isGapRule(field);
}

fn isGapRule(comptime field: []const u8) bool {
    return std.mem.startsWith(u8, field, "column_rule_") or std.mem.startsWith(u8, field, "row_rule_");
}

fn isGapRuleComponent(comptime field: []const u8, comptime suffix: []const u8) bool {
    return std.mem.eql(u8, field, "column_rule_" ++ suffix) or std.mem.eql(u8, field, "row_rule_" ++ suffix);
}

fn isScopedFlex(comptime field: []const u8) bool {
    return isGap(field) or std.mem.eql(u8, field, "flex_direction") or std.mem.eql(u8, field, "flex_wrap") or
        std.mem.eql(u8, field, "justify_content") or std.mem.eql(u8, field, "align_items") or std.mem.eql(u8, field, "justify_items") or
        std.mem.eql(u8, field, "align_self") or std.mem.eql(u8, field, "justify_self") or std.mem.eql(u8, field, "align_content") or
        std.mem.eql(u8, field, "flex_basis") or std.mem.eql(u8, field, "flex_grow") or
        std.mem.eql(u8, field, "flex_shrink") or std.mem.eql(u8, field, "order");
}

fn gapCssWide(value: []const u8) bool {
    for ([_][]const u8{ "inherit", "initial", "unset", "revert", "revert-layer" }) |name| {
        if (std.ascii.eqlIgnoreCase(value, name)) return true;
    }
    return false;
}

fn simpleGapIdent(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |ch| if (!std.ascii.isAlphabetic(ch) and ch != '-') return false;
    return true;
}

const GapComponent = union(enum) {
    normal,
    length: font.Length,
    math: struct { expression: font.Expression, percent_syntax: bool },

    fn parse(raw: []const u8) ParseError!GapComponent {
        if (std.ascii.eqlIgnoreCase(raw, "normal")) return .normal;
        if (!std.ascii.startsWithIgnoreCase(raw, "calc(")) {
            if (font.parse(raw)) |length| {
                if (length.magnitude < 0) return error.InvalidSyntax;
                if (length.unit == .percent) return error.UncertifiedComputedValue;
                return .{ .length = length };
            }
            // Prove only narrow forbidden token classes. Unrecognized units,
            // functions, escapes and CSS-wide cascade operations stay held.
            if (font.number(raw) != null or (simpleGapIdent(raw) and !gapCssWide(raw)))
                return error.InvalidSyntax;
            return error.UncertifiedComputedValue;
        }
        const expression = (try parseLinearLengthPercentage(raw)) orelse return error.InvalidSyntax;
        return .{ .math = .{ .expression = expression, .percent_syntax = std.mem.indexOfScalar(u8, raw, '%') != null } };
    }

    fn computed(component: GapComponent, comptime field: []const u8, bases: FontBases) ParseError!@typeInfo(@FieldType(Style, field)).optional.child {
        return switch (component) {
            .normal => initialLonghand(field).?,
            .length => |length| computedLength(field, length, bases),
            .math => |math| result: {
                // This renderer cannot yet carry the percentage basis of a
                // gap. Valid specified syntax is not proof of used geometry.
                if (math.percent_syntax) return error.UncertifiedComputedValue;
                const parts = try evaluateLinearLengthPercentage(math.expression, bases);
                if (parts.percent != 0) return error.UncertifiedComputedValue;
                break :result computedLength(field, .{ .unit = .px, .magnitude = @max(0, parts.px) }, bases);
            },
        };
    }
};

fn computedGapComponent(comptime field: []const u8, raw: []const u8, bases: FontBases) ParseError!@typeInfo(@FieldType(Style, field)).optional.child {
    return (try GapComponent.parse(raw)).computed(field, bases);
}

fn letterSpacingLength(text: []const u8) ParseError!font.Length {
    if (std.ascii.eqlIgnoreCase(text, "normal")) return .{ .magnitude = 0, .unit = .px };
    const length = font.parse(text) orelse return error.UnsupportedValue;
    if (length.unit == .percent) return error.UnsupportedValue;
    return length;
}

fn isLengthField(comptime field: []const u8) bool {
    const T = @typeInfo(@FieldType(Style, field)).optional.child;
    return T == FlexBasis or T == Height or T == MarginLength or T == VerticalAlign or T == PaddingLength or T == Width or T == Columns.Width or T == Columns.Gap or T == u32 or T == i32 or T == f64;
}

fn admitLength(comptime field: []const u8, value: []const u8) ?font.Length {
    if (comptime !isLengthField(field) or std.mem.eql(u8, field, "flex_grow") or
        std.mem.eql(u8, field, "flex_shrink") or std.mem.eql(u8, field, "order")) return null;
    const T = @typeInfo(@FieldType(Style, field)).optional.child;
    if (comptime T == FlexBasis) return Flex.deferredBasis(value);
    const physical = font.parsePhysical(value);
    const is_box_size = comptime (T == Height or T == Width);
    const length = physical orelse font.parse(value) orelse {
        if (is_box_size and contextualLengthMagnitude(value) == 0) return .{ .unit = .px, .magnitude = 0 };
        return null;
    };
    const preferred_absolute_height = comptime std.mem.eql(u8, field, "height");
    if (T == VerticalAlign) {
        // Preserve the historical exact pixel and zero-percent paths.
        if (length.unit == .em or length.unit == .rem) return length;
        if (length.unit == .px and length.magnitude != @trunc(length.magnitude)) return length;
        return null;
    }
    const exact_box_zero = is_box_size and length.unit == .px and length.magnitude == 0;
    if (T != f64 and physical == null and length.unit != .em and length.unit != .rem and
        !(preferred_absolute_height and length.unit == .px) and !exact_box_zero) return null;
    if (T != i32 and T != MarginLength and length.magnitude < 0) return null;
    return length;
}

fn computedLength(comptime field: []const u8, length: font.Length, bases: FontBases) ParseError!@typeInfo(@FieldType(Style, field)).optional.child {
    const px = length.resolve(bases.em, bases.rem);
    if (!std.math.isFinite(px) or @abs(px) > font.max_px) return error.ComputedLengthLimit;
    const T = @typeInfo(@FieldType(Style, field)).optional.child;
    if (T == f64) return px;
    if (T == VerticalAlign) {
        if (@abs(px) > 1024) return error.ComputedLengthLimit;
        // Chromium converts the resolved signed displacement to layout
        // coordinates by truncating toward zero in CSS px64.
        return .{ .px64 = @intFromFloat(px * 64) };
    }
    if (comptime std.mem.eql(u8, field, "border_width")) {
        if (bases.border_device_snap_1x and px >= 0) {
            // CSS Values 4: keep zero, round a positive sub-device-pixel
            // border up to one, and otherwise round down to device pixels.
            return @intFromFloat(if (px == 0) 0 else @max(1, @floor(px)));
        }
    }
    const integral = @round(px);
    // Only eliminate insignificant binary64 noise, not actual subpixel lengths.
    if (@abs(px - integral) > 1e-9) {
        if (comptime std.mem.eql(u8, field, "height")) return .{ .fractional_px = px };
        if (comptime std.mem.eql(u8, field, "margin_left")) {
            if (bases.retain_generated_inline_margin) return .{ .px64 = @intFromFloat(px * 64) };
        }
        if (comptime std.mem.eql(u8, field, "margin_bottom")) {
            const units = px * 64;
            if (bases.retain_positive_block_margin and units == @floor(units) and px > 0 and px <= 128)
                return .{ .px64 = @intFromFloat(units) };
        }
        return error.UnsupportedFractionalGeometry;
    }
    return switch (T) {
        Width, Height, MarginLength, PaddingLength, Columns.Width, Columns.Gap, FlexBasis => .{ .px = @intFromFloat(integral) },
        i32, u32 => @intFromFloat(integral),
        else => unreachable,
    };
}

fn isLineHeightWide(value: []const u8) bool {
    for ([_][]const u8{ "inherit", "initial", "unset", "revert", "revert-layer" }) |wide| {
        if (std.ascii.eqlIgnoreCase(value, wide)) return true;
    }
    return false;
}

/// Low-level callers may provide selector ancestry without computed
/// styles. In those cases look to HTML metadata, not CSS inference.
fn parentTextDirection(element: Element, ancestors: []const Element) TextStyle.Direction {
    if (ancestors.len == 0 and (element.root or element.nameEqual(element.tag, "html"))) return .root;
    for (ancestors) |parent| {
        if (parent.attr("dir")) |attribute| {
            if (std.ascii.eqlIgnoreCase(attribute, "ltr")) return .ltr;
            if (std.ascii.eqlIgnoreCase(attribute, "rtl")) return .rtl;
            if (std.ascii.eqlIgnoreCase(attribute, "auto")) return .unknown;
        }
        if (parent.nameEqual(parent.tag, "bdi")) return .unknown;
    }
    return .ltr;
}

fn resolveTextStyle(comptime field: []const u8, pending: ?Deferred, inherited: @FieldType(Style, field), stylesheet: ?Deferred, resolver: *vars.Resolver, authored: ?*bool, stylesheet_authored: bool, parent_direction: TextStyle.Direction) ParseError!@FieldType(Style, field) {
    const specified = pending orelse return inherited;
    var scratch: [vars.max_tokens]u8 = undefined;
    const raw = switch (specified) {
        .text_style => |value| value,
        .variable => |value| (try resolver.resolve(value, 0, &scratch)) orelse return inherited,
        else => unreachable,
    };
    const is_weight = comptime std.mem.eql(u8, field, "font_weight");
    const parse_value = if (is_weight) TextStyle.parseWeight else TextStyle.parseAlign;
    const parsed = parse_value(raw) catch |err| switch (err) {
        error.InvalidSyntax => return inherited,
        error.TextStyleLimit => return error.ComputedTextStyleLimit,
        error.UnsupportedSyntax => return error.UncertifiedComputedValue,
    };
    return switch (parsed) {
        .value => |value| if (is_weight) value.computed(inherited orelse TextStyle.initial_weight) else value.computed(inherited, parent_direction) orelse return error.UncertifiedComputedValue,
        .wide => |directive| switch (directive) {
            .inherit, .unset => inherited,
            .revert => blk: {
                if (authored) |flag| flag.* = false;
                break :blk inherited;
            },
            .initial => if (is_weight) TextStyle.initial_weight else TextStyle.initial_align,
            .revert_layer => blk: {
                if (authored) |flag| flag.* = stylesheet_authored;
                if (stylesheet) |prior| break :blk try resolveTextStyle(field, prior, inherited, null, resolver, authored, false, parent_direction);
                break :blk inherited;
            },
        },
    };
}

const FontFamilyWinner = struct {
    specified: ?Deferred,
    value: ?FontFamily.Computed,
};

fn resolveFontFamily(winner: FontFamilyWinner, inherited: ?FontFamily.Computed, stylesheet: ?FontFamilyWinner, resolver: *vars.Resolver) ParseError!?FontFamily.Computed {
    const specified = winner.specified orelse return winner.value;
    var scratch: [vars.max_tokens]u8 = undefined;
    const raw = switch (specified) {
        .font_family => |value| value,
        .variable => |value| (try resolver.resolve(value, 0, &scratch)) orelse return inherited,
        else => unreachable,
    };
    const result = FontFamily.parse(raw) catch |err| switch (err) {
        error.InvalidSyntax => return inherited,
        error.FontFamilyLimit => return error.ComputedFontFamilyLimit,
        error.UnsupportedSyntax => return error.UncertifiedComputedValue,
    };
    return switch (result) {
        .stack => |list| list,
        .directive => |wide| switch (wide) {
            .inherit, .unset, .revert => inherited,
            .initial => FontFamily.Computed{},
            .revert_layer => if (stylesheet) |prior| try resolveFontFamily(prior, inherited, null, resolver) else inherited,
        },
    };
}

const LineHeightWinner = struct {
    specified: ?Deferred,
    value: ?LineHeight.Computed,
};

fn resolveLineHeight(winner: LineHeightWinner, inherited: ?LineHeight.Computed, stylesheet: ?LineHeightWinner, resolver: *vars.Resolver, bases: LineHeight.Basis) ParseError!?LineHeight.Computed {
    const specified = winner.specified orelse return winner.value;
    var scratch: [vars.max_tokens]u8 = undefined;
    const resolved = switch (specified) {
        .line_height => |value| value,
        .variable => |value| (try resolver.resolve(value, 0, &scratch)) orelse return inherited,
        else => unreachable,
    };
    if (LineHeight.startsCalc(resolved)) {
        const math = LineHeight.parse(resolved) catch |err| return switch (err) {
            error.InvalidSyntax => inherited,
            error.LineHeightLimit => error.ComputedLineHeightLimit,
            else => error.UncertifiedComputedValue,
        };
        return math.compute(bases) catch |err| return switch (err) {
            error.UnsupportedUnit => error.UncertifiedComputedValue,
            else => error.ComputedLineHeightLimit,
        };
    }
    const raw = LineHeight.singleToken(resolved) catch |err| switch (err) {
        error.InvalidSyntax => return inherited,
        error.LineHeightLimit => return error.ComputedLineHeightLimit,
        else => return error.UncertifiedComputedValue,
    };
    if (std.ascii.eqlIgnoreCase(raw, "inherit") or std.ascii.eqlIgnoreCase(raw, "unset") or
        std.ascii.eqlIgnoreCase(raw, "revert")) return inherited; // This author-only cascade has no UA declaration for line-height.
    if (std.ascii.eqlIgnoreCase(raw, "initial")) return .normal;
    if (std.ascii.eqlIgnoreCase(raw, "revert-layer")) {
        // Stylesheet rules here are unlayered. An inline revert-layer rolls
        // back the element-attached styles first (except unsupported origins).
        if (stylesheet) |prior| return resolveLineHeight(prior, inherited, null, resolver, bases);
        return inherited;
    }
    const parsed = LineHeight.parse(raw) catch |err| switch (err) {
        error.InvalidSyntax => return inherited,
        error.LineHeightLimit => return error.ComputedLineHeightLimit,
        else => return error.UncertifiedComputedValue,
    };
    return parsed.compute(bases) catch |err| return switch (err) {
        error.UnsupportedUnit => error.UncertifiedComputedValue,
        else => error.ComputedLineHeightLimit,
    };
}

const BorderPart = enum { width, style, color };
pub const GapRuleOrder = enum { row_over_column, column_over_row };
pub const ColumnRuleColor = union(enum) { color: BorderColor, system: SystemColor };
const BorderDraftColor = union(enum) { color: BorderColor, system: SystemColor };
const BorderDraft = struct {
    width: font.Length = .{ .unit = .px, .magnitude = 3 },
    style: BorderStyle = .none,
    color: BorderDraftColor = .{ .color = .current_color },
};
const BorderValue = union(enum) {
    inherit,
    initial,
    revert,
    revert_layer,
    edges: [4]BorderDraft,
};

fn parseBorderColor(raw: []const u8) ParseError!ColumnRuleColor {
    if (std.ascii.eqlIgnoreCase(raw, "currentColor")) return .{ .color = .current_color };
    if (std.ascii.eqlIgnoreCase(raw, "transparent")) return .{ .color = .transparent };
    if (SystemColor.lookup(raw)) |system| return .{ .system = system };
    return .{ .color = .{ .rgb = try parseColor(raw) } };
}

fn parseBorderEndpoint(raw: []const u8) ParseError!ColumnRuleColor {
    return parseBorderColor(raw) catch |err| {
        if (ColorCSSOM.paintSdrSample(raw, .{})) |rgba| {
            if (rgba[3] > 0 and rgba[3] < 255)
                return .{ .color = .{ .rgb = .{ .r = rgba[0], .g = rgba[1], .b = rgba[2], .a = rgba[3] } } };
        }
        _ = invisibleText(raw, .{}) orelse return err;
        return .{ .color = .transparent };
    };
}

fn columnRuleFromDraft(draft: BorderDraftColor) ColumnRuleColor {
    return switch (draft) {
        .system => |system| .{ .system = system },
        .color => |color| .{ .color = color },
    };
}

fn parseBorderDraftEndpoint(raw: []const u8) ParseError!BorderDraftColor {
    return switch (try parseBorderEndpoint(raw)) {
        .system => |system| .{ .system = system },
        .color => |color| .{ .color = color },
    };
}

// Recognize only definitely-invalid direct declarations. An unrepresented
// but potentially valid component still reaches the normal strict parser.
fn definitelyInvalidBorder(property: Visual.Property, raw: []const u8) bool {
    if (property.group != .full and property.group != .width) return false;
    var tokens: Visual.Tokens = .{ .raw = raw };
    var count: usize = 0;
    var components: u3 = 0;
    var invalid = false;
    const cap: usize = if (property.group == .full) 3 else if (property.logical) |logical| switch (logical) {
        .inline_axis, .block_axis => 2,
        else => 1,
    } else if (property.side != null) 1 else 4;
    while (tokens.next() catch return false) |part| {
        if (isLineHeightWide(part)) return false;
        count += 1;
        invalid = invalid or count > cap;
        const literal = font.parse(part);
        // A signed literal length is invalid only when numerically negative.
        // The shared scanner knows CSS units and preserves signed zero.
        // Do not infer validity of calc(), var(), or unknown dimensions.
        const invalid_width = if (literal) |length| length.unit == .percent or length.magnitude < 0 else false;
        const width = invalid_width or Visual.borderWidth(part) != null;
        invalid = invalid or invalid_width;
        if (property.group == .width) {
            if (!width) return false;
            continue;
        }
        const component: u3 = if (width)
            1
        else if (Visual.borderStyle(part) != null)
            2
        else if (parseBorderDraftEndpoint(part)) |_|
            4
        else |_| if (ColorCSSOM.isPaintFunction(part) and ColorCSSOM.specified(part) == .valid)
            4
        else
            return false;
        invalid = invalid or components & component != 0;
        components |= component;
    }
    return invalid;
}

fn parseBorder(property: Visual.Property, raw: []const u8) ParseError!BorderValue {
    var tokens: Visual.Tokens = .{ .raw = raw };
    const first = (try tokens.next()) orelse return error.UnsupportedValue;
    if (isLineHeightWide(first)) {
        if (try tokens.next() != null) return error.UnsupportedValue;
        if (std.ascii.eqlIgnoreCase(first, "inherit")) return .inherit;
        if (std.ascii.eqlIgnoreCase(first, "revert-layer")) return .revert_layer;
        if (std.ascii.eqlIgnoreCase(first, "revert")) return .revert;
        return .initial;
    }
    var edges: [4]BorderDraft = @splat(.{});
    if (property.group == .full) {
        var draft: BorderDraft = .{};
        var width_seen = false;
        var style_seen = false;
        var color_seen = false;
        var term: ?[]const u8 = first;
        while (term) |part| : (term = try tokens.next()) {
            if (Visual.borderWidth(part)) |width| {
                if (width_seen) return error.UnsupportedValue;
                width_seen = true;
                draft.width = width;
            } else if (Visual.borderStyle(part)) |style| {
                if (style_seen) return error.UnsupportedValue;
                style_seen = true;
                draft.style = style;
            } else {
                if (color_seen) return error.UnsupportedValue;
                color_seen = true;
                draft.color = try parseBorderDraftEndpoint(part);
            }
        }
        return .{ .edges = @splat(draft) };
    }
    var source: [4]BorderDraft = @splat(.{});
    var count: usize = 0;
    var term: ?[]const u8 = first;
    while (term) |part| : (term = try tokens.next()) {
        const cap: usize = if (property.logical) |logical| switch (logical) {
            .inline_axis, .block_axis => 2,
            else => 1,
        } else if (property.side != null) 1 else source.len;
        if (count == cap) return error.UnsupportedValue;
        switch (property.group) {
            .width => source[count].width = Visual.borderWidth(part) orelse return error.UnsupportedValue,
            .style => source[count].style = Visual.borderStyle(part) orelse return error.UnsupportedValue,
            .color => source[count].color = try parseBorderDraftEndpoint(part),
            .full => unreachable,
        }
        count += 1;
    }
    for (0..4) |i| {
        const source_index: usize = if (property.side != null) 0 else switch (count) {
            1 => 0,
            2 => i % 2,
            3 => if (i == 3) 1 else i,
            4 => i,
            else => unreachable,
        };
        edges[i] = source[source_index];
    }
    return .{ .edges = edges };
}

fn legacyBorder(declarations: *Declarations, property: Visual.Property, value: []const u8, deferred: bool, important: bool) ParseError!bool {
    if (property.side != null or property.logical != null) return false;
    const single = @import("line_height.zig").singleToken(value) catch "";
    return switch (property.group) {
        .width => blk: {
            const index = comptime fieldIndex("border_width");
            if (!deferred and !std.ascii.eqlIgnoreCase(single, "inherit") and admitLength("border_width", single) == null) {
                _ = pixels(single, true) catch break :blk false;
            }
            try putLonghand(declarations, "border_width", index, if (deferred) value else single, deferred, important);
            break :blk true;
        },
        .color => blk: {
            const index = comptime fieldIndex("border_color");
            // Functional colors can contain spaces and still match the previous lane.
            if (!deferred and !std.ascii.eqlIgnoreCase(value, "inherit") and SystemColor.lookup(value) == null) {
                _ = parseColor(value) catch break :blk false;
            }
            try putLonghand(declarations, "border_color", index, value, deferred, important);
            break :blk true;
        },
        else => false,
    };
}

fn projectZeroSvgPrimitiveSpacing(style: *Style) void {
    inline for (.{ "padding_top", "padding_right", "padding_bottom", "padding_left" }) |field| {
        if (@field(style, field)) |length| {
            if (length == .px and length.px == 0) @field(style, field) = null;
        }
    }
    inline for (.{ "margin_top", "margin_right", "margin_bottom", "margin_left" }) |field| {
        if (@field(style, field)) |length| switch (length) {
            .px, .px64 => |px| if (px == 0) {
                @field(style, field) = null;
            },
            else => {},
        };
    }
}

fn provedZeroSvgPrimitiveBorders(borders: BorderCascade) bool {
    if (borders.all_inherit) return false;
    for (borders.candidates[0..4], 0..) |side, i| {
        if (side[0] == null and side[1] == null and side[2] == null) continue;
        const width = side[@backingInt(BorderPart.width)] orelse return false;
        if (width.deferred or width.logical_draft != null) return false;
        const parsed = parseBorder(width.property, width.raw) catch return false;
        if (parsed != .edges or parsed.edges[i].width.unit != .px or parsed.edges[i].width.magnitude != 0) return false;
        // Inherited/reverted/deferred edge fields may depend on wider paint
        // semantics, so this scoped witness accepts only typed literal edges.
        for (side) |maybe| {
            const entry = maybe orelse continue;
            if (entry.deferred or entry.logical_draft != null or
                (parseBorder(entry.property, entry.raw) catch return false) != .edges) return false;
        }
    }
    for (borders.candidates[4..]) |side| for (side) |candidate| {
        if (candidate != null) return false;
    };
    return true;
}

const BorderEntry = struct {
    property: Visual.Property,
    raw: []const u8,
    deferred: bool,
    order: u32,
    source_order: u32,
    logical_draft: ?u1 = null,

    fn outranks(new: BorderEntry, old: BorderEntry) bool {
        return new.order > old.order or (new.order == old.order and new.source_order >= old.source_order);
    }
};

const BorderCascade = struct {
    // Physical TRBL, then logical inline-start, inline-end, block-start,
    // block-end. Do not bind the second group before computing direction.
    candidates: [8][3]?BorderEntry = @splat(@splat(null)),
    active: bool = false,
    all_inherit: bool = false,

    fn add(self: *BorderCascade, property: Visual.Property, value: []const u8, deferred: bool, important: bool, active: bool, source_declaration: u16) void {
        self.active = self.active or active;
        const order = if (important) important_bit else 0;
        for (&self.candidates, 0..) |*side, i| {
            const logical_draft: ?u1 = if (property.logical) |logical| switch (logical) {
                .inline_axis => if (i == 4) 0 else if (i == 5) 1 else continue,
                .block_axis => if (i == 6) 0 else if (i == 7) 1 else continue,
                .inline_start => if (i == 4) 0 else continue,
                .inline_end => if (i == 5) 0 else continue,
                .block_start => if (i == 6) 0 else continue,
                .block_end => if (i == 7) 0 else continue,
            } else logical: {
                if (i >= 4 or !property.forSide(@fromBackingInt(@intCast(i)))) continue;
                break :logical null;
            };
            for (std.enums.values(BorderPart), 0..) |part, j| {
                if (property.group != .full and !std.mem.eql(u8, @tagName(property.group), @tagName(part))) continue;
                const slot = &side[j];
                const new: BorderEntry = .{ .property = property, .raw = value, .deferred = deferred, .order = order, .source_order = source_declaration, .logical_draft = logical_draft };
                if (slot.* == null or new.outranks(slot.*.?)) slot.* = new;
            }
        }
    }

    fn merge(self: *BorderCascade, from: BorderCascade, rank: u32, source_rule: u16, layer: ?u5, layer_aware: bool) void {
        self.active = self.active or from.active;
        self.all_inherit = self.all_inherit or from.all_inherit;
        for (from.candidates, 0..) |side, i| for (side, 0..) |maybe, j| {
            if (maybe) |source| {
                var entry = source;
                entry.order = declarationOrder(rank, layer, layer_aware, entry.order == important_bit);
                entry.source_order |= @as(u32, source_rule) << 16;
                const slot = &self.candidates[i][j];
                if (slot.* == null or entry.outranks(slot.*.?)) slot.* = entry;
            }
        };
    }

    fn hasSymmetricWidthOrColor(self: *const BorderCascade) bool {
        // A non-active cascade can only contain symmetric longhands;
        // physical top has both slots whenever any side has them.
        return self.candidates[0][@backingInt(BorderPart.width)] != null or
            self.candidates[0][@backingInt(BorderPart.color)] != null;
    }

    fn physicalValues(self: *const BorderCascade, physical: usize, rtl: bool) [3]?BorderEntry {
        const logical: usize = switch (physical) {
            0 => 6, // block-start
            1 => if (rtl) 4 else 5,
            2 => 7, // block-end
            3 => if (rtl) 5 else 4,
            else => unreachable,
        };
        var result = self.candidates[physical];
        for (&result, self.candidates[logical]) |*slot, entry| {
            if (entry) |new| {
                if (slot.* == null or new.outranks(slot.*.?)) slot.* = new;
            }
        }
        return result;
    }

    fn compute(self: *const BorderCascade, stylesheet: *const BorderCascade, parent: ?Borders, parent_omitted: u4, resolver: *vars.Resolver, bases: FontBases, scheme: ColorScheme.Scheme, rtl: bool, native_plate: ?*Program.NativePlateInk, css_computed_widths: bool) ParseError!Borders {
        var result: Borders = .{};
        var widths: [4]u32 = undefined;
        const parent_box = parent orelse Borders{};
        for (&result.edges, 0..) |*edge, i| {
            const inherited = parent_box.edges[i];
            const values = self.physicalValues(i, rtl);
            const earlier = stylesheet.physicalValues(i, rtl);
            const style_index = @backingInt(BorderPart.style);
            const bit = @as(u4, 1) << @as(u2, @intCast(i));
            const style = try borderWinner(values[style_index], earlier[style_index], resolver, null);
            const explicit = switch (style) {
                .edges => true,
                .initial => values[style_index] != null,
                .inherit => parent != null and parent_box.style_explicit_mask & bit != 0,
                .revert, .revert_layer => false,
            };
            if (explicit) result.style_explicit_mask |= bit;
            edge.style = switch (style) {
                .initial, .revert, .revert_layer => .none,
                .inherit => inherited.style,
                .edges => |drafts| drafts[i].style,
            };
            const native_color = if (native_plate) |plate| if (plate.wide == null) &plate.borders[i] else null else null;
            const wide_color = if (native_plate) |plate| if (plate.wide) |wide| &wide.borders[i] else null else null;
            const color = try borderWinnerWide(values[@backingInt(BorderPart.color)], earlier[@backingInt(BorderPart.color)], resolver, native_color, wide_color);
            if (color == .inherit and parent_omitted & bit != 0) return error.UncertifiedComputedValue;
            edge.color = switch (color) {
                .initial, .revert, .revert_layer => .current_color,
                .inherit => inherited.color,
                .edges => |drafts| switch (drafts[i].color) {
                    .color => |computed| computed,
                    .system => |system| .{ .rgb = systemRgb(system, scheme) },
                },
            };
            const visible = edge.style != .none and edge.style != .hidden;
            if (!visible and !css_computed_widths) continue;
            const width = try borderWinner(values[@backingInt(BorderPart.width)], earlier[@backingInt(BorderPart.width)], resolver, null);
            const px = switch (width) {
                .initial, .revert, .revert_layer => 3,
                .inherit => if (css_computed_widths)
                    if (parent_box.css_computed_widths) |parent_widths| parent_widths[i] else 3
                else
                    inherited.width,
                .edges => |drafts| try computedLength("border_width", drafts[i].width, bases),
            };
            widths[i] = px;
            if (visible) edge.width = px;
        }
        if (css_computed_widths) result.css_computed_widths = widths;
        return result;
    }
};

fn borderWinner(entry_option: ?BorderEntry, earlier: ?BorderEntry, resolver: *vars.Resolver, native_plate_ink: ?*?ColorCSSOM.OpaqueSdrSourceOver) ParseError!BorderValue {
    return borderWinnerWide(entry_option, earlier, resolver, native_plate_ink, null);
}

fn borderWinnerWide(entry_option: ?BorderEntry, earlier: ?BorderEntry, resolver: *vars.Resolver, native_plate_ink: ?*?ColorCSSOM.OpaqueSdrSourceOver, wide_ink: ?*?ColorCSSOM.WideInk) ParseError!BorderValue {
    const entry = entry_option orelse return .initial;
    var scratch: [vars.max_tokens]u8 = undefined;
    const raw = if (entry.deferred) (try resolver.resolve(entry.raw, 0, &scratch)) orelse return .initial else entry.raw;
    if (wide_ink != null and entry.deferred and entry.property.group == .color) {
        var tokens: Visual.Tokens = .{ .raw = raw };
        if (try tokens.next()) |value| {
            if (try tokens.next() == null) if (ColorCSSOM.resolveWideInk(value, .{})) |ink| {
                // New qualified owner only. Legacy parser may reduce an
                // opaque perceptual winner to 8-bit RGB even when it can
                // parse that declaration; preserve the original channels.
                if (ink.alpha != 1) return error.UncertifiedComputedValue;
                wide_ink.?.* = ink;
                return .{ .edges = @splat(.{ .color = .{ .color = .transparent } }) };
            };
        }
    }
    const parsed = parseBorder(entry.property, raw) catch |err| layer: {
        if (native_plate_ink != null and entry.deferred and entry.property.group == .color and err == error.UnsupportedValue) {
            var tokens: Visual.Tokens = .{ .raw = raw };
            const solid = (try tokens.next()) orelse return error.UncertifiedComputedValue;
            if (try tokens.next() == null and ColorCSSOM.isPaintFunction(solid)) {
                if (ColorCSSOM.resolveOpaqueSdrSourceOver(solid, .{})) |ink| {
                    if (ink.alpha > 0 and ink.alpha < 1) {
                        native_plate_ink.?.* = ink;
                        break :layer BorderValue{ .edges = @splat(.{ .color = .{ .color = .transparent } }) };
                    }
                }
            }
        }
        return if (entry.deferred and err == error.UnsupportedValue) error.UncertifiedComputedValue else err;
    };
    if (parsed == .revert_layer and entry.order & inline_bit != 0) {
        if (earlier) |prior| return borderWinnerWide(prior, null, resolver, native_plate_ink, wide_ink);
        return .revert;
    }
    if (parsed == .edges) if (entry.logical_draft) |index|
        return .{ .edges = @splat(parsed.edges[index]) };
    return parsed;
}

fn resolveOpacity(specified: Deferred, inherited: ?f64, stylesheet: ?Deferred, stylesheet_value: ?f64, resolver: *vars.Resolver) ParseError!f64 {
    var scratch: [vars.max_tokens]u8 = undefined;
    const resolved = switch (specified) {
        .opacity => |value| value,
        .variable => |value| (try resolver.resolve(value, 0, &scratch)) orelse return 1,
        else => unreachable,
    };
    const token = LineHeight.singleToken(resolved) catch |err| switch (err) {
        error.InvalidSyntax => return 1,
        else => return error.UncertifiedComputedValue,
    };
    if (std.ascii.eqlIgnoreCase(token, "inherit")) return inherited orelse 1;
    if (std.ascii.eqlIgnoreCase(token, "revert-layer")) {
        if (stylesheet) |earlier| {
            return resolveOpacity(earlier, inherited, null, null, resolver);
        }
        return stylesheet_value orelse 1;
    }
    if (isLineHeightWide(token)) return 1;
    return Visual.opacity(token) catch |err| switch (err) {
        error.InvalidSyntax => return 1,
        else => return error.UncertifiedComputedValue,
    };
}

// CSS Text Decoration: a decorating box's effect may paint through inline
// descendants, but the text-decoration-line property itself is not inherited.
// https://www.w3.org/TR/css-text-decor-4/#text-decoration-line-property
const Decoration = union(enum) {
    inherit,
    line: struct {
        kind: TextDecorationLine = .none,
        color: ?TextDecorationColor = null,
        thickness: ?font.Length = null,
    },
};
const DecorationPending = struct { raw: []const u8, shorthand: bool, variable: bool };

fn parseDecoration(raw: []const u8, shorthand: bool) ParseError!Decoration {
    var tokens: Visual.Tokens = .{ .raw = raw };
    const first = (try tokens.next()) orelse return error.InvalidSyntax;
    if (std.ascii.eqlIgnoreCase(first, "inherit") or std.ascii.eqlIgnoreCase(first, "initial") or std.ascii.eqlIgnoreCase(first, "unset")) {
        if (try tokens.next() != null) return error.InvalidSyntax;
        return if (std.ascii.eqlIgnoreCase(first, "inherit")) .inherit else .{ .line = .{} };
    }
    var line: ?TextDecorationLine = null;
    var style = false;
    var color: ?TextDecorationColor = null;
    var width: ?font.Length = null;
    var thickness_seen = false;
    var next: ?[]const u8 = first;
    while (next) |term| : (next = try tokens.next()) {
        if (std.ascii.eqlIgnoreCase(term, "none") or std.ascii.eqlIgnoreCase(term, "underline")) {
            if (line != null) return error.InvalidSyntax;
            line = if (std.ascii.eqlIgnoreCase(term, "none")) .none else .underline;
        } else if (shorthand and std.ascii.eqlIgnoreCase(term, "solid")) {
            if (style) return error.InvalidSyntax;
            style = true;
        } else if (shorthand and std.ascii.eqlIgnoreCase(term, "auto")) {
            if (thickness_seen) return error.InvalidSyntax;
            thickness_seen = true;
        } else if (shorthand) {
            if (font.parse(term)) |length| {
                if (thickness_seen or length.magnitude < 0) return error.InvalidSyntax;
                if (length.unit == .percent) return error.UnsupportedValue;
                thickness_seen = true;
                width = length;
            } else {
                if (color != null) return error.InvalidSyntax;
                color = try parseLonghand("text_decoration_color", term);
            }
        } else return error.UnsupportedValue;
    }
    return .{ .line = .{ .kind = line orelse .none, .color = color, .thickness = width } };
}

fn putDecoration(declarations: *Declarations, raw: []const u8, shorthand: bool, variable: bool, important: bool) ParseError!void {
    const index = comptime fieldIndex("text_decoration_line");
    if (!variable) _ = parseDecoration(raw, shorthand) catch |err| switch (err) {
        error.InvalidSyntax => return,
        else => return err,
    };
    const pending: Deferred = .{ .text_decoration = .{ .raw = raw, .shorthand = shorthand, .variable = variable } };
    declarations.putDeferred("text_decoration_line", index, pending, important);
    // Emit all compiled and reset longhands at the same cascade priority.
    if (shorthand) {
        declarations.putDeferred("text_decoration_color", comptime fieldIndex("text_decoration_color"), pending, important);
        declarations.putDeferred("text_decoration_thickness", comptime fieldIndex("text_decoration_thickness"), pending, important);
    }
}

fn resolveDecoration(specified: Deferred, inherited: ?TextDecorationLine, resolver: *vars.Resolver) ParseError!TextDecorationLine {
    const recipe = specified.text_decoration;
    var scratch: [vars.max_tokens]u8 = undefined;
    const value = if (recipe.variable) (try resolver.resolve(recipe.raw, 0, &scratch)) orelse return .none else recipe.raw;
    const decoration = parseDecoration(value, recipe.shorthand) catch |err| switch (err) {
        error.InvalidSyntax => return .none,
        else => return error.UncertifiedComputedValue,
    };
    return switch (decoration) {
        .inherit => inherited orelse .none,
        .line => |line| line.kind,
    };
}

fn evaluateFontSize(value: font.Expression, bases: FontBases) ParseError!f64 {
    return value.evaluate(.{
        .parent_font_px = bases.em,
        .root_font_px = bases.rem,
        .viewport = bases.viewport,
    }) catch |err| switch (err) {
        error.NoViewportBasis => error.MissingFontViewport,
        error.NoLineHeightBasis => error.UncertifiedComputedValue,
        else => error.ComputedLengthLimit,
    };
}

fn isOffset(comptime field: []const u8) bool {
    return @typeInfo(@FieldType(Style, field)).optional.child == Offset;
}

/// Exact affine components for painted background position expressions.
pub fn positionCalcBasis(raw: []const u8, em: f64, rem: f64) ParseError!font.LengthPercentage {
    return (try positionValue(raw, .{ .em = em, .rem = rem })).length_percentage;
}

fn positionValue(raw: []const u8, bases: FontBases) ParseError!Offset {
    const expression = font.parsePosition(raw) catch return error.UnsupportedValue;
    const result = expression.forPosition(.{
        .parent_font_px = bases.em,
        .root_font_px = bases.rem,
        .viewport = bases.viewport,
    }) catch |err| return switch (err) {
        error.NoViewportBasis => error.MissingFontViewport,
        else => error.ComputedLengthLimit,
    };
    return .{ .length_percentage = result };
}

/// Shared dependency-aware CSS math evaluation. Null is invalid syntax,
/// not a supported zero or an engine refusal. Keep each property's
/// percentage basis, range clamping and LayoutUnit policy at its caller.
fn computedLinearLengthPercentage(raw: []const u8, bases: FontBases) ParseError!?font.LengthPercentage {
    const expression = (try parseLinearLengthPercentage(raw)) orelse return null;
    return try evaluateLinearLengthPercentage(expression, bases);
}

fn parseLinearLengthPercentage(raw: []const u8) ParseError!?font.Expression {
    return parseLinearLengthPercentageScoped(raw, .legacy);
}

fn parseLinearLengthPercentageScoped(raw: []const u8, line_scope: font.LineUnits.Scope) ParseError!?font.Expression {
    return (if (line_scope == .legacy) font.parsePosition(raw) else font.parseBoxSizeWithLineUnits(raw, line_scope)) catch |err| return switch (err) {
        error.InvalidSyntax => null,
        error.NoLineHeightBasis => error.UncertifiedComputedValue, // Substituted invalid winner resets; do not recascade.
        error.ExpressionLimit => error.ComputedLengthLimit,
        else => error.UncertifiedComputedValue,
    };
}

fn evaluateLinearLengthPercentage(expression: font.Expression, bases: FontBases) ParseError!font.LengthPercentage {
    return expression.forPosition(.{
        .parent_font_px = bases.em,
        .root_font_px = bases.rem,
        .viewport = bases.viewport,
    }) catch |err| return switch (err) {
        error.NoViewportBasis => error.MissingFontViewport,
        error.NoLineHeightBasis => error.UncertifiedComputedValue,
        else => error.ComputedLengthLimit,
    };
}

// The typed calc parser keeps percentages separate from resolved lengths.
fn computedSpacingMath(comptime field: []const u8, raw: []const u8, bases: FontBases) ParseError!?@typeInfo(@FieldType(Style, field)).optional.child {
    const T = @typeInfo(@FieldType(Style, field)).optional.child;
    const parts = (try computedLinearLengthPercentage(raw, bases)) orelse return null;
    if (parts.percent != 0) {
        if (parts.px != 0) {
            const storage = bases.ordinary_inline_math orelse return error.UncertifiedComputedValue;
            return .{ .ordinary_affine = try storage.append(parts) };
        }
        if (comptime T == PaddingLength) return .{ .percent = @max(0, parts.percent) };
        if (@abs(parts.percent - @round(parts.percent)) > 1e-9) return error.UnsupportedFractionalGeometry;
        return .{ .percent = @intFromFloat(@round(parts.percent)) };
    }
    return try computedLength(field, .{
        .unit = .px,
        .magnitude = if (T == PaddingLength) @max(0, parts.px) else parts.px,
    }, bases);
}

// Open only verified literal viewport preferred-height/maximum-width here. In particular,
// an archive's ordinary width/pseudo-element compiler retains its established
// admission rules until sizing and painting on those owners are certified.
fn boxLiteralViewportMagnitude(comptime field: []const u8, raw: []const u8) ?f64 {
    const viewport_bound = comptime std.mem.eql(u8, field, "height") or std.mem.eql(u8, field, "max_width");
    if (!viewport_bound) return null;
    return font.defaultViewportMagnitude(raw);
}

/// Box sizing uses the actual viewport and font metrics. Keep any
/// unresolved containing-block percentage apart from absolute CSS pixels.
fn computedBoxSizeMath(comptime field: []const u8, raw: []const u8, bases: FontBases) ParseError!?@typeInfo(@FieldType(Style, field)).optional.child {
    if (boxLiteralViewportMagnitude(field, raw)) |units| {
        // A literal box size needs the capture/document's measured large
        // viewport, not the containing block or current visual viewport.
        // Negative substituted dimensions become invalid at computed time.
        if (units < 0) return initialLonghand(field);
        if (units != 0 and (bases.viewport == null or bases.viewport.?.large == null))
            return error.MissingFontViewport;
    }
    if (font.lineUnitSuffix(raw) and !font.startsMath(raw)) {
        _ = font.parseFontSizeWithLineUnits(raw, .syntax) catch |err| switch (err) {
            error.InvalidSyntax => return initialLonghand(field),
            error.ExpressionLimit => return error.ComputedLengthLimit,
            else => return error.UncertifiedComputedValue,
        };
    }
    var box_bases = bases;
    if (box_bases.viewport) |*viewport| if (viewport.large) |large| {
        // This is a box viewport policy, not a rewrite of the caller's
        // advance, spacing, font, coordinate or containing-block bases.
        viewport.width = large.width;
        viewport.height = large.height;
    };
    const box_expression = (try parseLinearLengthPercentageScoped(raw, winningLineScope(bases.lines))) orelse return null;
    const parts = try evaluateLinearLengthPercentage(box_expression, box_bases);
    const percent_syntax = std.mem.indexOfScalar(u8, raw, '%') != null;
    if (percent_syntax and std.mem.indexOf(u8, raw, "/*") != null) return error.UncertifiedComputedValue;
    if (percent_syntax) {
        if (parts.px != 0) {
            const T = @typeInfo(@FieldType(Style, field)).optional.child;
            if (comptime T == Width) {
                if (bases.ordinary_inline_math) |storage| return .{ .ordinary_affine = try storage.append(parts) };
            }
            return error.UncertifiedComputedValue;
        }
        const n = @max(0, parts.percent);
        if (n > 32768) return error.ComputedLengthLimit;
        if (@abs(n - @round(n)) > 1e-9) return error.UnsupportedFractionalGeometry;
        return .{ .percent = @intFromFloat(@round(n)) };
    }
    return try computedLength(field, .{ .unit = .px, .magnitude = @max(0, parts.px) }, bases);
}

fn parseChMargin(value: []const u8) ParseError!?f64 {
    if (value.len <= 2 or !std.ascii.endsWithIgnoreCase(value, "ch")) return null;
    const n = font.number(value[0 .. value.len - 2]) orelse return error.UnsupportedValue;
    if (!std.math.isFinite(n) or @abs(n) > 128) return error.UnsupportedValue;
    return n;
}

fn computedChMargin(units: f64, bases: FontBases) ParseError!MarginLength {
    if (units == 0) return .{ .px = 0 };
    const measure = bases.font_zero orelse return error.UncertifiedComputedValue;
    const basis = measure.advance_64(measure.ctx, bases.family, bases.em, bases.weight) orelse
        return error.UncertifiedComputedValue;
    const wide = units * @as(f64, @floatFromInt(basis));
    if (basis == 0 or !std.math.isFinite(wide) or @abs(wide) > font.max_px * 64)
        return error.ComputedLengthLimit;
    const used: i32 = @intFromFloat(wide);
    return if (@mod(used, 64) == 0) .{ .px = @divExact(used, 64) } else .{ .px64 = used };
}

fn parseScrollMargin(raw: []const u8) ParseError!font.Expression {
    // Scroll margins take lengths, not percentages, including zero percent.
    if (std.mem.indexOfScalar(u8, raw, '%') != null) return error.UnsupportedValue;
    return font.parsePosition(raw) catch return error.UnsupportedValue;
}

fn resolvedScrollMargin(raw: []const u8, bases: FontBases) ParseError!f64 {
    const expr = parseScrollMargin(raw) catch return error.UncertifiedComputedValue;
    const terms = expr.forPosition(.{ .parent_font_px = bases.em, .root_font_px = bases.rem, .viewport = bases.viewport }) catch |err| return switch (err) {
        error.NoViewportBasis => error.MissingFontViewport,
        else => error.ComputedLengthLimit,
    };
    if (terms.percent != 0 or !std.math.isFinite(terms.px) or @abs(terms.px) > font.max_px) return error.ComputedLengthLimit;
    return terms.px;
}

fn substitutedMarginComponent(value: []const u8, bases: FontBases) ParseError!?MarginLength {
    if (font.startsMath(value))
        return computedSpacingMath("margin_top", value, bases);
    if (try parseChMargin(value)) |units| return try computedChMargin(units, bases);
    if (admitLength("margin_top", value)) |length| return try computedLength("margin_top", length, bases);
    if (parseLonghand("margin_top", value)) |known| return known else |_| {}
    // Nonzero unitless values and known colors cannot be margins. These
    // are invalid at computed-value time, not permission to recascade.
    if (font.number(value) != null or ColorCSSOM.specified(value) == .valid) return null;
    return error.UncertifiedComputedValue;
}

fn absoluteLabToken(raw: []const u8) bool {
    const value = trim(raw);
    return (std.ascii.startsWithIgnoreCase(value, "lab(") or std.ascii.startsWithIgnoreCase(value, "oklab(")) and
        !ColorCSSOM.isPaintFunction(value);
}

fn retainWinningWideForeground(out: ?*?ColorCSSOM.WideInk, raw: []const u8, scheme: ColorScheme.Scheme, font_px: f64) bool {
    const slot = out orelse return false;
    // Current/inherited pigment is not supplied to this optical parser.
    // Missing colour channels and unresolved contextual dependencies hold.
    const exact = ColorCSSOM.resolveWideInk(raw, .{ .scheme = scheme, .font_px = font_px }) orelse return false;
    if (exact.alpha <= 0 or exact.alpha > 1) return false;
    slot.* = exact;
    return true;
}

fn resolveDeferred(comptime field: []const u8, deferred: Deferred, parent: Computed, resolver: *vars.Resolver, bases: FontBases, certify_values: bool, scheme_options: ColorScheme.Options, used_scheme: ?ColorScheme.Scheme, color_inherits: ?*bool) ParseError!@FieldType(Style, field) {
    if (comptime std.mem.eql(u8, field, "neutral_filter")) {
        if (deferred != .variable) return error.UncertifiedComputedValue;
        var scratch: [vars.max_tokens]u8 = undefined;
        const raw = (try resolver.resolve(deferred.variable, 0, &scratch)) orelse return error.UncertifiedComputedValue;
        if (std.ascii.eqlIgnoreCase(raw, "inherit")) return parent.style.neutral_filter;
        if (std.ascii.eqlIgnoreCase(raw, "initial") or std.ascii.eqlIgnoreCase(raw, "unset")) return .none;
        return NativeGray.Effect.resolved(raw) catch error.UncertifiedComputedValue;
    }
    if (deferred == .text_decoration) {
        if (comptime @FieldType(Style, field) != ?TextDecorationColor and @FieldType(Style, field) != ?UnderlineLength) unreachable;
        const recipe = deferred.text_decoration;
        var scratch: [vars.max_tokens]u8 = undefined;
        const raw = if (recipe.variable) (try resolver.resolve(recipe.raw, 0, &scratch)) orelse return null else recipe.raw;
        const decoration = parseDecoration(raw, true) catch |err| switch (err) {
            error.InvalidSyntax => return null,
            else => return error.UncertifiedComputedValue,
        };
        if (comptime @FieldType(Style, field) == ?UnderlineLength) {
            if (decoration == .inherit) return parent.style.text_decoration_thickness;
            const length = decoration.line.thickness orelse return .auto;
            const px = length.resolve(bases.em, bases.rem);
            if (!std.math.isFinite(px) or px < 0 or px > 32) return error.UncertifiedComputedValue;
            if (px >= 1 and px == @trunc(px)) return .{ .px = @intFromFloat(px) };
            return .{ .fractional_px = px };
        }
        return switch (decoration) {
            .inherit => parent.style.text_decoration_color,
            .line => |recipe_values| recipe_values.color, // null resets to currentColor
        };
    }
    if (deferred == .conic_background) {
        if (comptime !std.mem.eql(u8, field, "background_image")) unreachable;
        const authored = deferred.conic_background;
        var scratch: [vars.max_tokens]u8 = undefined;
        const resolved = (try resolver.resolve(authored, 0, &scratch)) orelse return null;
        const typed = StaticBackground.Conic.parse(resolved) catch return error.UncertifiedComputedValue;
        return .{ .raw = authored, .conic = typed };
    }
    if (deferred == .repeating_background) {
        if (comptime !std.mem.eql(u8, field, "background_image")) unreachable;
        const authored = deferred.repeating_background;
        var background_tokens: [vars.max_tokens]u8 = undefined;
        const resolved = (try resolver.resolve(authored, 0, &background_tokens)) orelse return null;
        // Publish only copied typed ink and the stable authored slice,
        // never text borrowed from variable resolution scratch.
        const ink = StaticBackground.repeatingDiagonal315(resolved) catch return error.UncertifiedComputedValue;
        return .{ .raw = authored, .repeating_diagonal_315 = ink };
    }
    if (deferred == .background_attachment_default) {
        if (comptime !std.mem.eql(u8, field, "background_attachment")) unreachable;
        return null;
    }
    if (comptime std.mem.eql(u8, field, "animation_delay")) {
        // Understood time tokens are computed by value, not borrowed from
        // temporary variable memory or assumed zero because a scalar is 0.
        if (deferred != .variable) unreachable;
        var scratch: [vars.max_tokens]u8 = undefined;
        const raw = (try resolver.resolve(deferred.variable, 0, &scratch)) orelse return .{};
        if (std.ascii.eqlIgnoreCase(raw, "inherit")) return parent.style.animation_delay orelse AnimationDelay{};
        if (std.ascii.eqlIgnoreCase(raw, "initial") or std.ascii.eqlIgnoreCase(raw, "unset")) return .{};
        _ = cssom_values.timeValue(raw, "animation-delay", true) catch |err| switch (err) {
            error.Invalid => return .{}, // CSS-invalid at computed-value time, not lower winner.
            error.Unsupported => return error.UncertifiedComputedValue,
        };
        return AnimationDelay.parse(raw) catch return error.UncertifiedComputedValue;
    }
    if (deferred == .wrap_from_white_space) {
        if (comptime @FieldType(Style, field) != ?TextWrapMode) unreachable;
        var wrap_scratch: [vars.max_tokens]u8 = undefined;
        const raw = (try resolver.resolve(deferred.wrap_from_white_space, 0, &wrap_scratch)) orelse return parent.style.text_wrap_mode;
        if (std.ascii.eqlIgnoreCase(raw, "inherit") or std.ascii.eqlIgnoreCase(raw, "unset")) return parent.style.text_wrap_mode;
        if (std.ascii.eqlIgnoreCase(raw, "initial")) return .wrap;
        return TextWrapMode.ofWhiteSpace(parseLonghand("white_space", raw) catch return error.UncertifiedComputedValue);
    }
    if (deferred == .border_image_reset) {
        if (comptime @FieldType(Style, field) != ?BorderImageSource and @FieldType(Style, field) != ?BorderImageSlice) unreachable;
        if (deferred.border_image_reset.len != 0) {
            var border_scratch: [vars.max_tokens]u8 = undefined;
            const resolved = (try resolver.resolve(deferred.border_image_reset, 0, &border_scratch)) orelse return null;
            if (std.ascii.eqlIgnoreCase(resolved, "inherit")) return @field(parent.style, field);
            // The companion border declarations certify the shorthand grammar.
        }
        return null;
    }
    if (deferred == .background_reset) {
        if (comptime @FieldType(Style, field) != ?StaticBackground.Decl) unreachable;
        return null;
    }
    if (deferred == .width_reset) {
        if (comptime @FieldType(Style, field) != ?Width) unreachable;
        return null;
    }
    if (deferred == .uniform_tile_size) {
        if (comptime !std.mem.eql(u8, field, "background_size")) unreachable;
        const size = StaticBackground.UniformTile.size(deferred.uniform_tile_size, bases.em, bases.rem, winningLineScope(bases.lines)) catch
            return error.UncertifiedComputedValue;
        return .{ .raw = "", .horizontal = .{ .uniform_tile_size = size } };
    }
    if (deferred == .box_size_expression) {
        if (comptime @FieldType(Style, field) != ?Width and @FieldType(Style, field) != ?Height) unreachable;
        return try computedBoxSizeMath(field, deferred.box_size_expression, bases);
    }
    if (deferred == .ch_margin) {
        if (comptime @FieldType(Style, field) != ?MarginLength) unreachable;
        return try computedChMargin(deferred.ch_margin, bases);
    }
    if (deferred == .spacing_expression) {
        if (comptime @FieldType(Style, field) != ?PaddingLength and @FieldType(Style, field) != ?MarginLength) unreachable;
        // Direct expressions were typed before cascade. Eval happens only
        // after the actual element/root font bases become available.
        return try computedSpacingMath(field, deferred.spacing_expression, bases);
    }
    if (deferred == .scroll_margin_expression) {
        if (comptime !std.mem.eql(u8, field, "scroll_margin_top")) unreachable;
        return try resolvedScrollMargin(deferred.scroll_margin_expression, bases);
    }
    if (deferred == .logical_edge_inherit) {
        if (comptime !logicalEdge(field)) unreachable;
        return inheritedLogicalEdge(field, parent.style);
    }
    if (deferred == .logical_edge_pair) {
        if (comptime !logicalEdge(field)) unreachable;
        const pair = deferred.logical_edge_pair;
        var scratch: [vars.max_tokens]u8 = undefined;
        const raw = (try resolver.resolve(pair.raw, 0, &scratch)) orelse return initialLogicalEdge(field);
        if (std.ascii.eqlIgnoreCase(raw, "inherit")) return inheritedLogicalEdge(field, parent.style);
        if (std.ascii.eqlIgnoreCase(raw, "initial") or std.ascii.eqlIgnoreCase(raw, "unset")) return initialLogicalEdge(field);
        const two = parseLogicalEdgePair(raw) catch return error.UncertifiedComputedValue;
        const value = two[@intFromBool(pair.end)];
        if (comptime isOffset(field)) return parseLonghand(field, value) catch (try positionValue(value, bases));
        if (font.startsMath(value)) return try computedSpacingMath(field, value, bases);
        if (admitLength(field, value)) |length| return try computedLength(field, length, bases);
        return parseLonghand(field, value) catch return error.UncertifiedComputedValue;
    }
    if (deferred == .offset_expression) {
        if (comptime !isOffset(field)) unreachable;
        return try positionValue(deferred.offset_expression, bases);
    }
    if (deferred == .font_size_expression) {
        if (comptime !std.mem.eql(u8, field, "font_size")) unreachable;
        const expression = font.parseFontSizeWithLineUnits(deferred.font_size_expression, winningLineScope(bases.lines)) catch |err| return switch (err) {
            error.NoLineHeightBasis => error.UncertifiedComputedValue,
            error.ExpressionLimit => error.ComputedLengthLimit,
            else => error.UnsupportedValue,
        };
        return try evaluateFontSize(expression, bases);
    }
    if (deferred == .line_height_minimum) {
        if (comptime !std.mem.eql(u8, field, "min_height")) unreachable;
        return try computeLineHeightMinimum(deferred.line_height_minimum, bases);
    }
    if (deferred == .length) {
        if (comptime !isLengthField(field)) unreachable;
        return try computedLength(field, deferred.length, bases);
    }
    if (deferred == .scheme) {
        if (comptime !std.mem.eql(u8, field, "color_scheme")) unreachable;
        return try chooseScheme(deferred.scheme, scheme_options);
    }
    if (deferred == .stock_foreground) {
        if (comptime !std.mem.eql(u8, field, "color")) unreachable;
        if (!bases.stock_legacy_rgba_foreground) return error.UnsupportedAlphaColor;
        return deferred.stock_foreground;
    }
    if (deferred == .paint_color) {
        if (comptime !std.mem.eql(u8, field, "color")) unreachable;
        const palette = used_scheme orelse scheme_options.browser_default;
        if (retainWinningWideForeground(bases.foreground_only, deferred.paint_color, palette, bases.em)) return null;
        return try resolvePaintColor(.{ .raw = deferred.paint_color, .scheme = palette, .font_px = bases.em }, parent.style.color orelse systemRgb(.canvas_text, palette), bases.stock_legacy_rgba_foreground);
    }
    if (deferred == .system_color) {
        if (comptime @typeInfo(@FieldType(Style, field)).optional.child != Color) unreachable;
        return systemRgb(deferred.system_color, used_scheme orelse scheme_options.browser_default);
    }
    if (deferred == .outline_math) {
        if (comptime !isOutlineLength(field)) unreachable;
        const expression = try outlineExpression(deferred.outline_math);
        const x: ?f64 = if (expression.needsXHeight()) basis: {
            const metric = bases.ahem_x_height orelse return error.UnsupportedValue;
            const x64 = metric.measure_64(metric.ctx, bases.family, bases.em, bases.weight) orelse return error.UnsupportedValue;
            break :basis @as(f64, @floatFromInt(x64)) / 64;
        } else null;
        const resolved = expression.forPosition(.{ .parent_font_px = bases.em, .root_font_px = bases.rem, .x_height_px = x }) catch return error.UnsupportedValue;
        const px = if (comptime std.mem.eql(u8, field, "outline_width")) @max(0, resolved.px) else resolved.px;
        return .{ .source = .{ .unit = .px, .magnitude = px } };
    }
    if (deferred == .gap_math) {
        if (comptime !isGap(field)) unreachable;
        return try computedGapComponent(field, deferred.gap_math, bases);
    }
    const inherited = comptime std.mem.eql(u8, field, "fill") or std.mem.eql(u8, field, "stroke") or std.mem.eql(u8, field, "stroke_width") or std.mem.eql(u8, field, "caption_side") or std.mem.eql(u8, field, "text_transform") or std.mem.eql(u8, field, "color_scheme") or std.mem.eql(u8, field, "color") or std.mem.eql(u8, field, "white_space") or std.mem.eql(u8, field, "overflow_wrap") or std.mem.eql(u8, field, "word_break") or std.mem.eql(u8, field, "letter_spacing") or std.mem.eql(u8, field, "tab_size") or std.mem.eql(u8, field, "text_underline_offset") or std.mem.eql(u8, field, "text_align_last") or std.mem.eql(u8, field, "text_wrap_style") or std.mem.eql(u8, field, "text_wrap_mode") or std.mem.eql(u8, field, "text_box_edge") or std.mem.eql(u8, field, "font_variant_ligatures") or std.mem.eql(u8, field, "font_variant_numeric") or std.mem.eql(u8, field, "font_feature_settings") or std.mem.eql(u8, field, "font_variation_settings") or std.mem.eql(u8, field, "direction") or isFragmentLineCount(field) or std.mem.eql(u8, field, "font_size");
    const invalid = if (inherited) @field(parent.style, field) else null;
    var scratch: [vars.max_tokens]u8 = undefined;
    const unresolved = switch (deferred) {
        .variable, .flex_flow, .gap_shorthand, .place_content, .place_self, .columns_shorthand, .gap_rule_shorthand, .flex_shorthand, .radius_shorthand, .overflow_shorthand, .padding_shorthand, .margin_shorthand, .list_shorthand => |raw| raw,
        else => unreachable,
    };
    const value = (try resolver.resolve(unresolved, 0, &scratch)) orelse {
        if (comptime std.mem.eql(u8, field, "pointer_events")) return parent.style.pointer_events;
        if (comptime std.mem.eql(u8, field, "scrollbar_color")) return parent.style.scrollbar_color;
        if (comptime std.mem.eql(u8, field, "list_style")) return parent.style.list_style;
        if (comptime std.mem.eql(u8, field, "list_style_position")) return parent.style.list_style_position;
        if (comptime std.mem.eql(u8, field, "appearance")) return .none;
        if (comptime std.mem.eql(u8, field, "box_sizing")) return .content_box;
        if (color_inherits) |flag| flag.* = true;
        if (comptime @FieldType(Style, field) == ?Height or isScopedFlex(field) or (isMulticol(field) and !isFragmentLineCount(field)) or isScopedPaint(field) or std.mem.eql(u8, field, "transform") or std.mem.eql(u8, field, "translate") or std.mem.eql(u8, field, "scale") or std.mem.eql(u8, field, "touch_action") or scrollbarField(field)) return initialLonghand(field);
        return invalid;
    };
    if (comptime @FieldType(Style, field) == ?ClipPath) {
        // Never return a borrowed polygon slice from resolver scratch.
        if (std.ascii.startsWithIgnoreCase(value, "polygon(")) {
            const typed = try parseLonghand(field, value);
            if (typed == .local_polygon) return error.UncertifiedComputedValue;
            return typed;
        }
    }
    if (comptime @FieldType(Style, field) == ?StaticBackground.Decl) {
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return @field(parent.style, field);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) return null;
        if (comptime std.mem.eql(u8, field, "background_image")) {
            if (StaticBackground.DiagonalLinear.candidate(value)) {
                const gradient = StaticBackground.DiagonalLinear.parse(value) catch return error.UncertifiedComputedValue;
                const a = bases.gradient_allocator orelse return error.UncertifiedComputedValue;
                const owned = a.create(StaticBackground.DiagonalLinear.Gradient) catch return error.VariableLimit;
                owned.* = gradient;
                return .{ .raw = "", .horizontal = .{ .diagonal_computed = owned } };
            }
            if (StaticBackground.Layered.candidate(value))
                return .{ .raw = "", .layered = StaticBackground.Layered.parse(value) catch return error.UncertifiedComputedValue };
        }
        if (comptime std.mem.eql(u8, field, "background_size")) {
            return .{ .raw = "", .tiled_sizes = StaticBackground.Layered.sizes(value) catch return error.UncertifiedComputedValue };
        }
        return StaticBackground.ownedHorizontalDeclaration(comptime cssName(field), value) catch {
            if (comptime std.mem.eql(u8, field, "background_image")) {
                const ramp = StaticBackground.ObservedRamp.parse(value) catch return error.UncertifiedComputedValue;
                return .{ .raw = "", .horizontal = .{ .observed_ramp = ramp } };
            }
            return error.UncertifiedComputedValue;
        };
    }
    if (std.ascii.eqlIgnoreCase(value, "inherit")) {
        if (comptime std.mem.eql(u8, field, "appearance")) return error.UncertifiedComputedValue;
        if (color_inherits) |flag| flag.* = true;
        if (comptime logicalEdge(field)) return inheritedLogicalEdge(field, parent.style);
        return @field(parent.style, field);
    }
    if (std.ascii.eqlIgnoreCase(value, "initial")) {
        if (comptime std.mem.eql(u8, field, "color_scheme")) return try chooseScheme("normal", scheme_options);
        if (comptime std.mem.eql(u8, field, "color")) return systemRgb(.canvas_text, used_scheme orelse scheme_options.browser_default);
        if (comptime std.mem.eql(u8, field, "caption_side")) return .top;
        return initialLonghand(field);
    }
    if (std.ascii.eqlIgnoreCase(value, "unset")) {
        if (comptime std.mem.eql(u8, field, "pointer_events")) return parent.style.pointer_events;
        if (comptime std.mem.eql(u8, field, "scrollbar_color")) return parent.style.scrollbar_color;
        if (comptime std.mem.eql(u8, field, "list_style")) return parent.style.list_style;
        if (comptime std.mem.eql(u8, field, "list_style_position")) return parent.style.list_style_position;
        if (comptime std.mem.eql(u8, field, "appearance")) return .none;
        if (comptime std.mem.eql(u8, field, "box_sizing")) return .content_box;
        if (color_inherits) |flag| flag.* = true;
        if (comptime @FieldType(Style, field) == ?Height or isScopedFlex(field) or (isMulticol(field) and !isFragmentLineCount(field)) or isScopedPaint(field) or std.mem.eql(u8, field, "transform") or std.mem.eql(u8, field, "translate") or std.mem.eql(u8, field, "scale") or std.mem.eql(u8, field, "touch_action") or scrollbarField(field)) return initialLonghand(field);
        return invalid;
    }
    if (deferred == .list_shorthand) {
        if (comptime @FieldType(Style, field) != ?ListStyle and @FieldType(Style, field) != ?ListStylePosition) unreachable;
        const parts = parseBoundedListStyle(value) catch return error.UncertifiedComputedValue;
        return if (comptime @FieldType(Style, field) == ?ListStyle) parts.kind else parts.position;
    }
    if (deferred == .gap_rule_shorthand) {
        if (comptime !isGapRule(field)) unreachable;
        const values = (try parseBorder(.{ .group = .full }, value));
        if (values != .edges) return error.UncertifiedComputedValue;
        const draft = values.edges[0];
        if (comptime isGapRuleComponent(field, "width")) return try computedLength(field, draft.width, bases);
        if (comptime isGapRuleComponent(field, "style")) return draft.style;
        return columnRuleFromDraft(draft.color);
    }
    if (comptime isGapRuleComponent(field, "width")) {
        const length = Visual.borderWidth(value) orelse return error.UncertifiedComputedValue;
        return try computedLength(field, length, bases);
    }
    if (deferred == .columns_shorthand) {
        if (comptime @FieldType(Style, field) != ?Columns.Count and @FieldType(Style, field) != ?Columns.Width) unreachable;
        const values = Columns.shorthand(value) catch |err| return switch (err) {
            error.InvalidSyntax => initialLonghand(field),
            else => error.UncertifiedComputedValue,
        };
        if (comptime @FieldType(Style, field) == ?Columns.Count) return try parseLonghand(field, values.count);
        return try columnWidth(values.width, bases);
    }
    if (comptime @FieldType(Style, field) == ?Columns.Width) return columnWidth(value, bases) catch |err| switch (err) {
        error.InvalidSyntax => initialLonghand(field),
        else => err,
    };
    if (deferred == .margin_shorthand) {
        if (comptime @FieldType(Style, field) != ?MarginLength) unreachable;
        const values = spacing(value) catch return error.UncertifiedComputedValue;
        const edges = .{ "margin_top", "margin_right", "margin_bottom", "margin_left" };
        var result: [4]MarginLength = undefined;
        // Substitution may change the component count. Validate the entire
        // shorthand, including parts whose individual declarations lose.
        for (values, 0..) |raw, i| {
            result[i] = (try substitutedMarginComponent(raw, bases)) orelse return null;
        }
        inline for (edges, 0..) |edge, i| {
            if (comptime std.mem.eql(u8, field, edge)) return result[i];
        }
        unreachable;
    }
    if (deferred == .padding_shorthand) {
        if (comptime @FieldType(Style, field) != ?PaddingLength) unreachable;
        const values = spacing(value) catch return error.UncertifiedComputedValue;
        const edges = .{ "padding_top", "padding_right", "padding_bottom", "padding_left" };
        var result: [4]PaddingLength = undefined;
        for (values, 0..) |raw, i| {
            result[i] = if (std.ascii.startsWithIgnoreCase(raw, "calc("))
                (try computedSpacingMath("padding_top", raw, bases)) orelse return null
            else if (admitLength("padding_top", raw)) |length|
                try computedLength("padding_top", length, bases)
            else
                parseLonghand("padding_top", raw) catch return error.UncertifiedComputedValue;
        }
        inline for (edges, 0..) |edge, i| {
            if (comptime std.mem.eql(u8, field, edge)) return result[i];
        }
        unreachable;
    }
    if (deferred == .overflow_shorthand) {
        if (comptime @FieldType(Style, field) != ?Overflow) unreachable;
        const pair = overflowPair(value) catch return .visible;
        return pair[if (comptime std.mem.eql(u8, field, "overflow_x")) 0 else 1];
    }
    if (comptime @FieldType(Style, field) == ?Width) {
        if (widthReset(field, value)) return null;
    }
    if (comptime @FieldType(Style, field) == ?Overflow)
        return overflowValue(value) catch .visible;
    if (deferred == .radius_shorthand) {
        const ci = comptime cornerIndex(field);
        if (comptime ci == null) unreachable;
        return (PaintRadius.shorthand(value) catch return error.UncertifiedComputedValue)[ci.?];
    }
    if (deferred == .flex_shorthand) {
        // Cascaded var() does not revive declarations defeated earlier.
        if (Flex.invalidUnitlessBasis(value)) return initialLonghand(field);
        const result = Flex.sizing(value) catch return error.UncertifiedComputedValue;
        if (comptime std.mem.eql(u8, field, "flex_basis")) {
            if (result.deferred_basis) |length| return try computedLength(field, length, bases);
            return result.basis;
        }
        if (comptime std.mem.eql(u8, field, "flex_grow")) return result.grow;
        if (comptime std.mem.eql(u8, field, "flex_shrink")) return result.shrink;
        unreachable;
    }
    if (deferred == .place_self) {
        if (comptime @FieldType(Style, field) != ?AlignSelf) unreachable;
        const pair = placeSelfPair(value) catch return error.UncertifiedComputedValue;
        return pair[if (comptime std.mem.eql(u8, field, "align_self")) 0 else 1];
    }
    if (deferred == .place_content) {
        if (comptime @FieldType(Style, field) != ?JustifyContent) unreachable;
        const pair = placeContentPair(value) catch return error.UncertifiedComputedValue;
        return pair[if (comptime std.mem.eql(u8, field, "align_content")) 0 else 1];
    }
    if (deferred == .flex_flow) {
        if (comptime !std.mem.eql(u8, field, "flex_direction") and !std.mem.eql(u8, field, "flex_wrap")) unreachable;
        const result = Flex.flow(value) catch return error.UncertifiedComputedValue;
        return if (comptime std.mem.eql(u8, field, "flex_direction")) result.direction else result.wrap;
    }
    if (comptime isGap(field)) {
        if (deferred == .gap_shorthand) {
            const list = Flex.gaps(value) catch return error.UncertifiedComputedValue;
            // Parse both axes before admitting either. Invalid winning
            // substituted math resets the shorthand; it never recascades.
            const row = GapComponent.parse(list.row) catch |err| return if (err == error.InvalidSyntax) initialLonghand(field) else err;
            const column = GapComponent.parse(list.column) catch |err| return if (err == error.InvalidSyntax) initialLonghand(field) else err;
            const row_value = try row.computed("row_gap", bases);
            const column_value = try column.computed("column_gap", bases);
            return if (comptime std.mem.eql(u8, field, "row_gap")) row_value else column_value;
        }
        return computedGapComponent(field, value, bases) catch |err| return if (err == error.InvalidSyntax) initialLonghand(field) else err;
    }
    if (comptime isOffset(field)) {
        return parseLonghand(field, value) catch (try positionValue(value, bases));
    }
    if (comptime @FieldType(Style, field) == ?Filter or @FieldType(Style, field) == ?BackdropFilter or @FieldType(Style, field) == ?TextDecorationColor or isScopedFlex(field) or isScopedPaint(field)) {
        if (comptime @FieldType(Style, field) == ?FlexBasis) {
            if (Flex.deferredBasis(value)) |length| return try computedLength(field, length, bases);
        }
        return parseLonghand(field, value) catch return error.UncertifiedComputedValue;
    }
    if (comptime std.mem.eql(u8, field, "font_size")) {
        if (std.ascii.eqlIgnoreCase(value, "medium")) return font.initial_px;
        const expression = font.parseFontSizeWithLineUnits(value, winningLineScope(bases.lines)) catch |err| switch (err) {
            error.InvalidSyntax => return invalid,
            error.NoLineHeightBasis => return error.UncertifiedComputedValue,
            error.ExpressionLimit => return error.ComputedLengthLimit,
            else => return error.UncertifiedComputedValue,
        };
        return try evaluateFontSize(expression, bases);
    }
    if (comptime std.mem.eql(u8, field, "scroll_margin_top")) return try resolvedScrollMargin(value, bases);
    if (comptime std.mem.eql(u8, field, "min_height")) {
        if (try lineHeightMinimumMagnitude(value)) |units| return try computeLineHeightMinimum(units, bases);
    }
    if (comptime std.mem.eql(u8, field, "letter_spacing")) {
        return try computedLength(field, letterSpacingLength(value) catch return error.UncertifiedComputedValue, bases);
    }
    if (comptime isLengthField(field)) {
        const T = @typeInfo(@FieldType(Style, field)).optional.child;
        if (comptime T == MarginLength) {
            if (try parseChMargin(value)) |units| return try computedChMargin(units, bases);
        }
        if (comptime T == PaddingLength or T == MarginLength) {
            if (font.startsMath(value)) return computedSpacingMath(field, value, bases);
        }
        if (comptime T == Width or T == Height) {
            if (font.startsMath(value) or boxLiteralViewportMagnitude(field, value) != null or font.advancedViewportSuffix(value) or font.lineUnitSuffix(value))
                return computedBoxSizeMath(field, value, bases);
        }
        if (admitLength(field, value)) |length| return try computedLength(field, length, bases);
    }
    if (comptime std.mem.eql(u8, field, "color_scheme")) {
        // Bad substituted grammar is invalid at computed-value time. Only
        // unreconciled implementation gaps remain strict-mode errors.
        _ = ColorScheme.parse(value) catch |err| switch (err) {
            error.InvalidSyntax => return invalid,
            else => return if (certify_values) error.UncertifiedComputedValue else invalid,
        };
        return try chooseScheme(value, scheme_options);
    }
    if (comptime @typeInfo(@FieldType(Style, field)).optional.child == Color) {
        if (comptime std.mem.eql(u8, field, "color")) {
            if (translucentHslForeground(value)) |color| {
                if (!bases.stock_legacy_rgba_foreground) return error.UnsupportedAlphaColor;
                return color;
            }
            if (bases.foreground_only != null and absoluteLabToken(value)) {
                switch (ColorCSSOM.specified(value)) {
                    .valid => {
                        const palette = used_scheme orelse scheme_options.browser_default;
                        if (retainWinningWideForeground(bases.foreground_only, value, palette, bases.em)) return null;
                        return error.UncertifiedComputedValue;
                    },
                    .invalid => {
                        if (color_inherits) |flag| flag.* = true;
                        return invalid;
                    },
                    .unsupported => return error.UncertifiedComputedValue,
                }
            }
            if (ColorCSSOM.isPaintFunction(value)) switch (ColorCSSOM.specified(value)) {
                .valid => {
                    const palette = used_scheme orelse scheme_options.browser_default;
                    if (retainWinningWideForeground(bases.foreground_only, value, palette, bases.em)) return null;
                    return try resolvePaintColor(.{ .raw = value, .scheme = palette, .font_px = bases.em }, parent.style.color orelse systemRgb(.canvas_text, palette), bases.stock_legacy_rgba_foreground);
                },
                .invalid => {
                    if (color_inherits) |flag| flag.* = true;
                    return invalid;
                },
                .unsupported => return error.UncertifiedComputedValue,
            };
        }
        if (SystemColor.lookup(value)) |system| return systemRgb(system, used_scheme orelse scheme_options.browser_default);
        if (@import("rgb.zig").analyze(value)) |result| return switch (result) {
            .opaque_rgb => |rgb| .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] },
            .translucent => if (comptime std.mem.eql(u8, field, "background_color"))
                try parseLonghand(field, value)
            else if (comptime std.mem.eql(u8, field, "color")) rgb_text: {
                if (!bases.stock_legacy_rgba_foreground) return error.UnsupportedAlphaColor;
                break :rgb_text try translucentForeground(value);
            } else error.UnsupportedAlphaColor,
            .unsupported => error.UncertifiedComputedValue,
            .invalid => blk: {
                if (color_inherits) |flag| flag.* = true;
                break :blk invalid;
            },
        };
    }
    if (comptime std.mem.eql(u8, field, "box_shadow")) {
        if (certify_values) {
            if (compactInsetShadowStack(value)) |compact| return compact else |_| {}
            if (ExteriorList.complementaryBlackPair(value, .{ .em = bases.em, .rem = bases.rem })) |pair|
                return .{ .exterior_pair = pair }
            else |_| {}
            if (ExteriorList.ringWithTransparentSlots(value, .{ .em = bases.em, .rem = bases.rem })) |ring| {
                const layer = ring.authorOrder()[0];
                return .{ .exterior = .{
                    .x = .{ .magnitude = @floatFromInt(layer.x), .unit = .px },
                    .y = .{ .magnitude = @floatFromInt(layer.y), .unit = .px },
                    .blur = .{ .magnitude = @floatFromInt(layer.blur), .unit = .px },
                    .spread = .{ .magnitude = @floatFromInt(layer.spread), .unit = .px },
                    .color = .{ .r = layer.rgba[0], .g = layer.rgba[1], .b = layer.rgba[2], .a = layer.rgba[3] },
                    .source_slots = ring.source_len,
                    .live_source_mask = ring.live_source_mask,
                } };
            } else |_| {}
            if (ExteriorList.observeExterior(value, .{ .em = bases.em, .rem = bases.rem })) |observed|
                return .{ .observed_clipped_exterior = observed }
            else |_| {}
        }
    }
    if (comptime std.mem.eql(u8, field, "grid_template_columns") or std.mem.eql(u8, field, "grid_template_rows")) {
        if (certify_values)
            return parseLonghand(field, value) catch (Grid.List.parseComputed(value, bases.rem) catch return error.UncertifiedComputedValue);
    }
    if (comptime std.mem.eql(u8, field, "touch_action")) return TouchAction.Value.parse(value) catch .auto;
    if (comptime scrollbarField(field)) {
        if (std.ascii.eqlIgnoreCase(value, "initial")) return initialLonghand(field);
        // Complex palette values stay held, never silently lowered to auto.
        if (comptime std.mem.eql(u8, field, "scrollbar_color"))
            return Scrollbar.material(value, .{ .scheme = used_scheme }) catch return error.UncertifiedComputedValue;
        return parseLonghand(field, value) catch return initialLonghand(field);
    }
    if (comptime std.mem.eql(u8, field, "scale")) {
        return cssom_values.computedScaleFactors(value, .{}) catch |err| return switch (err) {
            error.Invalid => .none,
            else => error.UncertifiedComputedValue,
        };
    }
    if (comptime std.mem.eql(u8, field, "transform")) {
        if (bases.archive_local_translation) {
            if (Translate.listArchiveLocal(value)) |local| return local else |_| {}
        }
    }
    if (comptime std.mem.eql(u8, field, "fill")) {
        if (bases.direct_vector_fill) {
            if (SvgLab.parse(value)) |lab| return .{ .vector_lab = lab };
        }
    }
    return parseLonghand(field, value) catch {
        if (certify_values) return error.UncertifiedComputedValue;
        if (color_inherits) |flag| flag.* = true;
        return invalid;
    };
}

fn columnWidth(raw: []const u8, bases: FontBases) ParseError!Columns.Width {
    if (std.ascii.eqlIgnoreCase(raw, "auto")) return .auto;
    return try computedLength("column_width", try Columns.length(raw), bases);
}

fn chooseScheme(value: []const u8, options: ColorScheme.Options) ParseError!ColorScheme.Scheme {
    const parsed = ColorScheme.parse(value) catch return error.UnsupportedValue;
    const chosen = ColorScheme.choose(&parsed, options);
    if (chosen.adjust_author_colors) return error.UnsupportedValue;
    return chosen.scheme;
}

pub fn systemRgb(system: SystemColor, palette: ColorScheme.Scheme) Color {
    const rgb = system.rgb(palette);
    return .{ .r = rgb[0], .g = rgb[1], .b = rgb[2] };
}

fn widthReset(comptime field: []const u8, raw: []const u8) bool {
    const initial = if (comptime std.mem.eql(u8, field, "max_width")) "none" else "auto";
    return std.ascii.eqlIgnoreCase(raw, initial) or std.ascii.eqlIgnoreCase(raw, "initial") or std.ascii.eqlIgnoreCase(raw, "unset");
}

/// The first component always belongs to the block axis. Positional
/// overflow and baseline keywords require additional used-value behavior.
fn placeContentPair(raw: []const u8) ParseError![2]JustifyContent {
    var tokens: Visual.Tokens = .{ .raw = raw };
    const block = (try tokens.next()) orelse return error.UnsupportedValue;
    const inline_value = (try tokens.next()) orelse block;
    if (try tokens.next() != null) return error.UnsupportedValue;
    const alignment = Flex.word(JustifyContent, block) orelse return error.UnsupportedValue;
    if (alignment == .left or alignment == .right) return error.UnsupportedValue;
    const justify = Flex.word(JustifyContent, inline_value) orelse return error.UnsupportedValue;
    return .{ alignment, justify };
}

fn placeSelfPair(raw: []const u8) ParseError![2]AlignSelf {
    var tokens: Visual.Tokens = .{ .raw = raw };
    const block = (try tokens.next()) orelse return error.UnsupportedValue;
    const inline_value = (try tokens.next()) orelse block;
    if (try tokens.next() != null) return error.UnsupportedValue;
    return .{
        Flex.word(AlignSelf, block) orelse return error.UnsupportedValue,
        Flex.word(AlignSelf, inline_value) orelse return error.UnsupportedValue,
    };
}

// Keep property-specialized parser scratch in its own bounded call frame.
noinline fn putLonghand(declarations: *Declarations, comptime field: []const u8, comptime index: usize, value: []const u8, deferred: bool, important: bool) ParseError!void {
    if (comptime @FieldType(Style, field) == ?Grid.Areas) {
        // A deferred variable expansion would not have stable rule lifetime.
        if (deferred) return error.UnsupportedValue;
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, Grid.Areas{}, important);
    }

    if (comptime std.mem.eql(u8, field, "cursor")) {
        if (deferred) return error.UnsupportedValue;
        return switch (CursorValue.parse(value) catch return error.UnsupportedValue) {
            .keyword => |cursor| declarations.put(field, index, cursor, important),
            .inherit => declarations.putInherit(field, index, important),
            .initial => declarations.put(field, index, CursorKeyword.auto, important),
            .invalid => {},
        };
    }
    if (comptime std.mem.eql(u8, field, "list_style") or std.mem.eql(u8, field, "list_style_position")) {
        if (std.ascii.eqlIgnoreCase(value, "unset")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial"))
            return declarations.put(field, index, if (comptime std.mem.eql(u8, field, "list_style")) ListStyle.disc else ListStylePosition.outside, important);
    }
    if (comptime std.mem.eql(u8, field, "pointer_events")) {
        if (std.ascii.eqlIgnoreCase(value, "unset")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, PointerEvents.auto, important);
    }
    if (comptime std.mem.eql(u8, field, "text_decoration_line"))
        return putDecoration(declarations, value, false, deferred, important);
    if (comptime std.mem.eql(u8, field, "appearance")) {
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return error.UnsupportedValue;
    }
    if (comptime @FieldType(Style, field) == ?BorderImageSource or @FieldType(Style, field) == ?BorderImageSlice) {
        if (deferred) return declarations.putDeferred(field, index, .{ .variable = value }, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putDeferred(field, index, .{ .border_image_reset = "" }, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?StaticBackground.Decl) {
        // The published style may borrow authored stylesheet bytes, but
        // never the transient var() resolver buffer.
        if (deferred) {
            if (comptime std.mem.eql(u8, field, "background_image")) {
                if (StaticBackground.Conic.candidate(value))
                    return declarations.putDeferred(field, index, .{ .conic_background = value }, important);
                if (std.ascii.startsWithIgnoreCase(value, "repeating-linear-gradient("))
                    return declarations.putDeferred(field, index, .{ .repeating_background = value }, important);
            }
            const supported = if (comptime std.mem.eql(u8, field, "background_image"))
                std.ascii.startsWithIgnoreCase(value, "linear-gradient(to right,") or StaticBackground.DiagonalLinear.candidate(value)
            else if (comptime std.mem.eql(u8, field, "background_position"))
                std.ascii.startsWithIgnoreCase(value, "left ")
            else if (comptime std.mem.eql(u8, field, "background_size"))
                std.mem.count(u8, value, ",") == 2
            else
                false;
            if (!supported) return error.UnsupportedValue;
            return declarations.putDeferred(field, index, .{ .variable = value }, important);
        }
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putDeferred(field, index, .background_reset, important);
        if (comptime std.mem.eql(u8, field, "background_size")) {
            if (StaticBackground.UniformTile.hasLineUnits(value)) {
                // Exact integral checks apply to the computed used size,
                // not the fractional authored lh/rlh coefficient.
                return declarations.putDeferred(field, index, .{ .uniform_tile_size = value }, important);
            }
        }
        const recipe = StaticBackground.declaration(comptime cssName(field), value) catch return error.UnsupportedValue;
        return declarations.put(field, index, recipe, important);
    }
    if (comptime std.mem.eql(u8, field, "stroke") or std.mem.eql(u8, field, "stroke_width")) {
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial"))
            return declarations.put(field, index, initialLonghand(field).?, important);
    }
    if (deferred) {
        if (comptime @FieldType(Style, field) == ?Visibility) return error.UnsupportedValue;
        return declarations.putDeferred(field, index, .{ .variable = value }, important);
    }
    if (comptime std.mem.eql(u8, field, "scroll_margin_top")) {
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, 0, important);
        _ = try parseScrollMargin(value);
        return declarations.putDeferred(field, index, .{ .scroll_margin_expression = value }, important);
    }
    if (comptime @FieldType(Style, field) == ?Isolation) {
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, Isolation.auto, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?ClipPath) {
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, @as(ClipPath, .none), important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?UnderlineLength) {
        if (std.ascii.eqlIgnoreCase(value, "inherit") or (std.mem.eql(u8, field, "text_underline_offset") and std.ascii.eqlIgnoreCase(value, "unset")))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, @as(UnderlineLength, .auto), important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?TabSize) {
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, initialLonghand(field).?, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?Visibility) {
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset") or std.ascii.eqlIgnoreCase(value, "revert"))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, Visibility.visible, important);
        return declarations.put(field, index, parseLonghand(field, value) catch return, important);
    }
    if (comptime isOutlineField(field)) {
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset") or std.ascii.eqlIgnoreCase(value, "revert")) {
            return declarations.put(field, index, initialOutline(field), important);
        }
        if (comptime isOutlineLength(field)) {
            if (LineHeight.startsCalc(value) and !deferred) {
                _ = outlineExpression(value) catch |err| switch (err) {
                    error.InvalidSyntax => return,
                    else => return err,
                };
                return declarations.putDeferred(field, index, .{ .outline_math = value }, important);
            }
        }
        const parsed = parseLonghand(field, value) catch |err| switch (err) {
            error.InvalidSyntax => return,
            else => return err,
        };
        return declarations.put(field, index, parsed, important);
    }
    if (comptime std.mem.eql(u8, field, "caption_side")) {
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime std.mem.eql(u8, field, "letter_spacing")) {
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, 0, important);
        return declarations.putDeferred(field, index, .{ .length = try letterSpacingLength(value) }, important);
    }
    if (comptime std.mem.eql(u8, field, "text_indent")) {
        if (deferred) return error.UnsupportedValue;
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, 0, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime std.mem.eql(u8, field, "text_overflow")) {
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, .clip, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime std.mem.eql(u8, field, "text_transform")) {
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, .none, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?FontNumeric or @FieldType(Style, field) == ?FontFeatures or @FieldType(Style, field) == ?FontVariations) {
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, initialLonghand(field).?, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime std.mem.eql(u8, field, "object_fit")) {
        if (deferred) return error.UnsupportedValue;
        if (std.ascii.eqlIgnoreCase(value, "inherit")) return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, ObjectFit.fill, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?FontLigatures) {
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, FontLigatures.normal, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?TextWrapMode) {
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, TextWrapMode.wrap, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime @FieldType(Style, field) == ?TextWrapStyle) {
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, TextWrapStyle.auto, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime std.mem.eql(u8, field, "text_align_last") or std.mem.eql(u8, field, "direction")) {
        if (std.ascii.eqlIgnoreCase(value, "initial"))
            return declarations.put(field, index, if (comptime std.mem.eql(u8, field, "direction")) .ltr else .auto, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "revert") or std.ascii.eqlIgnoreCase(value, "revert-layer"))
            return error.UnsupportedValue;
        return declarations.put(field, index, parseLonghand(field, value) catch return, important);
    }
    if (comptime @FieldType(Style, field) == ?WordBreak) {
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, WordBreak.normal, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        return declarations.put(field, index, try parseLonghand(field, value), important);
    }
    if (comptime std.mem.eql(u8, field, "overflow_wrap")) {
        if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.put(field, index, .normal, important);
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.putInherit(field, index, important);
        if (std.ascii.eqlIgnoreCase(value, "revert") or std.ascii.eqlIgnoreCase(value, "revert-layer"))
            return error.UnsupportedValue;
        return declarations.put(field, index, parseLonghand(field, value) catch return, important);
    }
    if (comptime logicalEdge(field)) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, initialLogicalEdge(field), important);
    }
    if (comptime @FieldType(Style, field) == ?Width) {
        if (widthReset(field, value)) return declarations.putDeferred(field, index, .width_reset, important);
    }
    if (comptime @FieldType(Style, field) == ?Overflow) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, .visible, important);
    }
    if (comptime std.mem.eql(u8, field, "min_height")) {
        if (try lineHeightMinimumMagnitude(value)) |units| return declarations.putDeferred(field, index, .{ .line_height_minimum = units }, important);
    }
    if (comptime @FieldType(Style, field) == ?Width or @FieldType(Style, field) == ?Height) {
        if (font.startsMath(value) or boxLiteralViewportMagnitude(field, value) != null or font.advancedViewportSuffix(value) or font.lineUnitSuffix(value)) {
            _ = font.parseFontSizeWithLineUnits(value, .syntax) catch |err| return switch (err) {
                error.InvalidSyntax => if (font.lineUnitSuffix(value)) return else return error.UnsupportedValue,
                error.ExpressionLimit => error.ComputedLengthLimit,
                else => error.UnsupportedValue,
            };
            return declarations.putDeferred(field, index, .{ .box_size_expression = value }, important);
        }
    }
    if (comptime @FieldType(Style, field) == ?MarginLength) {
        if (try parseChMargin(value)) |units|
            return declarations.putDeferred(field, index, .{ .ch_margin = units }, important);
    }
    if (comptime @FieldType(Style, field) == ?PaddingLength or @FieldType(Style, field) == ?MarginLength) {
        if (font.startsMath(value)) {
            _ = font.parsePosition(value) catch |err| return switch (err) {
                error.ExpressionLimit => error.ComputedLengthLimit,
                else => error.UnsupportedValue,
            };
            return declarations.putDeferred(field, index, .{ .spacing_expression = value }, important);
        }
    }
    if (comptime isOffset(field)) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, .auto, important);
        if (!std.ascii.eqlIgnoreCase(value, "inherit") and !std.ascii.eqlIgnoreCase(value, "auto")) {
            if (parseLonghand(field, value)) |offset| return declarations.put(field, index, offset, important) else |_| {
                _ = font.parsePosition(value) catch return error.UnsupportedValue;
                return declarations.putDeferred(field, index, .{ .offset_expression = value }, important);
            }
        }
    }
    if (comptime @FieldType(Style, field) == ?Filter or @FieldType(Style, field) == ?BackdropFilter or @FieldType(Style, field) == ?TextDecorationColor or @FieldType(Style, field) == ?Height or @FieldType(Style, field) == ?MarginLength or isScopedFlex(field) or (isMulticol(field) and !isFragmentLineCount(field)) or isScopedPaint(field) or std.mem.eql(u8, field, "transform") or std.mem.eql(u8, field, "translate")) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, initialLonghand(field), important);
    }
    if (comptime std.mem.eql(u8, field, "scrollbar_color")) {
        if (std.ascii.eqlIgnoreCase(value, "unset")) return declarations.putInherit(field, index, important);
    }
    if (comptime std.mem.eql(u8, field, "scale") or std.mem.eql(u8, field, "touch_action") or scrollbarField(field)) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, initialLonghand(field), important);
    }
    if (std.ascii.eqlIgnoreCase(value, "inherit") or
        ((std.mem.eql(u8, field, "font_size") or std.mem.eql(u8, field, "color_scheme") or std.mem.eql(u8, field, "color")) and std.ascii.eqlIgnoreCase(value, "unset"))) return declarations.putInherit(field, index, important);
    if (comptime @FieldType(Style, field) == ?Float or @FieldType(Style, field) == ?Clear) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, .none, important);
    }
    if (comptime isMulticol(field)) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or (std.ascii.eqlIgnoreCase(value, "unset") and !isFragmentLineCount(field)))
            return declarations.put(field, index, initialLonghand(field), important);
        if (comptime isFragmentLineCount(field)) {
            if (std.ascii.eqlIgnoreCase(value, "unset")) return declarations.putInherit(field, index, important);
        }
        if (comptime isGapRuleComponent(field, "width")) {
            const length = Visual.borderWidth(value) orelse return error.UnsupportedValue;
            return declarations.putDeferred(field, index, .{ .length = length }, important);
        }
        if (comptime @FieldType(Style, field) == ?Columns.Width) {
            if (std.ascii.eqlIgnoreCase(value, "auto")) return declarations.put(field, index, .auto, important);
            const length = Columns.length(value) catch |err| switch (err) {
                error.InvalidSyntax => return,
                else => return err,
            };
            return declarations.putDeferred(field, index, .{ .length = length }, important);
        }
        const parsed = parseLonghand(field, value) catch |err| switch (err) {
            error.InvalidSyntax => return,
            else => return err,
        };
        return declarations.put(field, index, parsed, important);
    }
    if (comptime isGap(field)) {
        const component = GapComponent.parse(value) catch |err| switch (err) {
            error.InvalidSyntax => return,
            error.UncertifiedComputedValue => return error.UnsupportedValue,
            else => return err,
        };
        return switch (component) {
            .normal => declarations.put(field, index, initialLonghand(field), important),
            .length => |length| declarations.putDeferred(field, index, .{ .length = length }, important),
            .math => declarations.putDeferred(field, index, .{ .gap_math = value }, important),
        };
    }
    if (comptime std.mem.eql(u8, field, "opacity")) {
        if (!isLineHeightWide(value)) _ = Visual.opacity(value) catch |err| switch (err) {
            error.InvalidSyntax => return,
            error.UnsupportedValue => return error.UnsupportedValue,
        };
        return declarations.putDeferred(field, index, .{ .opacity = value }, important);
    }
    if (comptime std.mem.eql(u8, field, "font_weight") or std.mem.eql(u8, field, "text_align")) {
        const parse_value = if (comptime std.mem.eql(u8, field, "font_weight")) TextStyle.parseWeight else TextStyle.parseAlign;
        _ = parse_value(value) catch |err| switch (err) {
            error.InvalidSyntax => return,
            error.TextStyleLimit => return error.ComputedTextStyleLimit,
            error.UnsupportedSyntax => return error.UnsupportedValue,
        };
        return declarations.putDeferred(field, index, .{ .text_style = value }, important);
    }
    if (comptime std.mem.eql(u8, field, "font_family")) {
        _ = FontFamily.parse(value) catch |err| switch (err) {
            error.InvalidSyntax => return, // Invalid direct declarations do not take a cascade slot.
            error.FontFamilyLimit => return error.ComputedFontFamilyLimit,
            error.UnsupportedSyntax => return error.UnsupportedValue,
        };
        return declarations.putDeferred(field, index, .{ .font_family = value }, important);
    }
    if (comptime std.mem.eql(u8, field, "line_height")) {
        if (LineHeight.startsCalc(value)) {
            _ = LineHeight.parse(value) catch |err| return switch (err) {
                error.InvalidSyntax => {},
                error.LineHeightLimit => error.ComputedLineHeightLimit,
                else => error.UnsupportedValue,
            };
            return declarations.putDeferred(field, index, .{ .line_height = value }, important);
        }
        const token = LineHeight.singleToken(value) catch |err| switch (err) {
            error.InvalidSyntax => return,
            error.LineHeightLimit => return error.ComputedLineHeightLimit,
            else => return error.UnsupportedValue,
        };
        if (!isLineHeightWide(token)) {
            _ = LineHeight.parse(token) catch |err| switch (err) {
                // A definitely malformed direct declaration never takes a
                // cascade slot; larger unimplemented grammars fail closed.
                error.InvalidSyntax => return,
                error.LineHeightLimit => return error.ComputedLineHeightLimit,
                else => return error.UnsupportedValue,
            };
        }
        return declarations.putDeferred(field, index, .{ .line_height = token }, important);
    }
    if (comptime std.mem.eql(u8, field, "content")) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            return declarations.put(field, index, @as(GeneratedContent, .suppressed), important);
    }
    if (comptime std.mem.eql(u8, field, "color_scheme")) {
        const scheme = if (std.ascii.eqlIgnoreCase(value, "initial")) "normal" else value;
        _ = ColorScheme.parse(scheme) catch return error.UnsupportedValue;
        return declarations.putDeferred(field, index, .{ .scheme = scheme }, important);
    }
    if (comptime @typeInfo(@FieldType(Style, field)).optional.child == Color) {
        if (comptime std.mem.eql(u8, field, "color")) {
            if (std.ascii.eqlIgnoreCase(value, "initial")) return declarations.putDeferred(field, index, .{ .system_color = .canvas_text }, important);
        }
        if (comptime std.mem.eql(u8, field, "background_color")) {
            // Use the pending winner slot, without changing the used color or
            // the separately retained, inheritable context-dependent paint.
            if (std.ascii.eqlIgnoreCase(value, "transparent") or Program.exactTransparentHex(value))
                return declarations.putDeferred(field, index, .{ .paint_color = value }, important);
        }
        if (comptime std.mem.eql(u8, field, "color") or std.mem.eql(u8, field, "background_color")) {
            if (ColorCSSOM.isPaintFunction(value)) {
                switch (ColorCSSOM.specified(value)) {
                    .valid => return declarations.putDeferred(field, index, .{ .paint_color = value }, important),
                    .invalid => return,
                    .unsupported => return error.UnsupportedValue,
                }
            }
        }
        if (SystemColor.lookup(value)) |system| return declarations.putDeferred(field, index, .{ .system_color = system }, important);
        if (@import("rgb.zig").analyze(value)) |result| {
            if (result == .invalid) return;
        }
    }
    if (comptime std.mem.eql(u8, field, "font_size")) {
        if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "medium"))
            return declarations.put(field, index, font.initial_px, important);
        _ = font.parseFontSizeWithLineUnits(value, .syntax) catch |err| switch (err) {
            error.InvalidSyntax => return,
            error.ExpressionLimit => return error.ComputedLengthLimit,
            else => return error.UnsupportedValue,
        };
        return declarations.putDeferred(field, index, .{ .font_size_expression = value }, important);
    }
    if (comptime isLengthField(field)) {
        if (admitLength(field, value)) |length| return declarations.putDeferred(field, index, .{ .length = length }, important);
    }
    declarations.put(field, index, try parseLonghand(field, value), important);
}

fn lineHeightMinimumMagnitude(raw: []const u8) ParseError!?f64 {
    const value = LineHeight.singleToken(raw) catch return null;
    if (value.len <= 2 or !std.ascii.endsWithIgnoreCase(value, "lh") or std.ascii.endsWithIgnoreCase(value, "rlh")) return null;
    const magnitude = font.number(value[0 .. value.len - 2]) orelse return error.UnsupportedValue;
    if (magnitude < 0) return error.UnsupportedValue;
    return magnitude;
}

fn computeLineHeightMinimum(units: f64, bases: FontBases) ParseError!Height {
    if (units == 0) return .{ .px = 0 };
    const leading = ((bases.lines orelse return error.UncertifiedComputedValue).computed orelse return error.UncertifiedComputedValue).used(bases.em) catch return error.ComputedLineHeightLimit;
    if (leading == .font_metrics) return error.UncertifiedComputedValue;
    // Preserve the existing integral min-height layout boundary. Never let
    // unsupported fractional or font-metric-dependent minima disappear.
    return computedLength("min_height", .{ .unit = .px, .magnitude = units * leading.px }, bases);
}

fn putFontShorthand(declarations: *Declarations, raw: []const u8, important: bool) ParseError!void {
    const shorthand = FontShorthand.parse(raw) catch |err| switch (err) {
        error.InvalidSyntax => return,
        else => return err,
    };
    const size = comptime fieldIndex("font_size");
    if (shorthand.wide) |directive| {
        if (FontShorthand.exactWord(directive, "revert-layer")) {
            declarations.putDeferred("font_size", size, .font_size_revert_layer, important);
        } else if (FontShorthand.exactWord(directive, "revert")) {
            declarations.putInherit("font_size", size, important);
        } else try putLonghand(declarations, "font_size", size, shorthand.size, false, important);
    } else try putLonghand(declarations, "font_size", size, shorthand.size, false, important);
    try putLonghand(declarations, "font_weight", comptime fieldIndex("font_weight"), shorthand.weight, false, important);
    try putLonghand(declarations, "line_height", comptime fieldIndex("line_height"), shorthand.leading, false, important);
    try putLonghand(declarations, "font_family", comptime fieldIndex("font_family"), shorthand.family, false, important);
    const ligatures = comptime fieldIndex("font_variant_ligatures");
    if (shorthand.wide) |directive| {
        if (FontShorthand.exactWord(directive, "inherit unset revert revert-layer"))
            declarations.putInherit("font_variant_ligatures", ligatures, important)
        else
            declarations.put("font_variant_ligatures", ligatures, FontLigatures.normal, important);
    } else declarations.put("font_variant_ligatures", ligatures, FontLigatures.normal, important);
    inline for (.{ "font_variant_numeric", "font_feature_settings", "font_variation_settings" }) |field| {
        const idx = comptime fieldIndex(field);
        if (shorthand.wide != null and FontShorthand.exactWord(shorthand.wide.?, "inherit unset revert revert-layer"))
            declarations.putInherit(field, idx, important)
        else
            declarations.put(field, idx, initialLonghand(field).?, important);
    }
}

const DeclarationEntries = struct {
    rest: []const u8,

    fn next(self: *DeclarationEntries) ParseError!?[]const u8 {
        while (self.rest.len != 0) {
            // At a declaration boundary, CSS comments are trivia, not
            // part of the next property name. Do not scan through a name
            // or value: comments there still belong to their own grammar.
            self.rest = std.mem.trimStart(u8, self.rest, " \t\r\n\x0c");
            while (std.mem.startsWith(u8, self.rest, "/*")) {
                const end = std.mem.indexOfPos(u8, self.rest, 2, "*/") orelse return error.InvalidSyntax;
                self.rest = std.mem.trimStart(u8, self.rest[end + 2 ..], " \t\r\n\x0c");
            }
            if (self.rest.len == 0) return null;
            const name_end = std.mem.indexOfScalar(u8, self.rest, ':');
            const is_font_family = if (name_end) |end| FontShorthand.exactWord(trim(self.rest[0..end]), "font font-family") else false;
            const end = if (is_font_family)
                FontFamily.declarationDelimiter(self.rest, ';') catch |err| return fontBoundaryError(err)
            else
                try vars.declarationEnd(self.rest);
            const entry = trim(self.rest[0..end]);
            self.rest = if (end < self.rest.len) self.rest[end + 1 ..] else "";
            if (entry.len != 0) return entry;
        }
        return null;
    }
};

const DeclarationEntry = struct {
    name: []const u8,
    value: []const u8,

    fn split(raw: []const u8) ParseError!DeclarationEntry {
        const sep = std.mem.indexOfScalar(u8, raw, ':') orelse return error.InvalidSyntax;
        const name = trim(raw[0..sep]);
        if (name.len == 0) return error.InvalidSyntax;
        return .{ .name = name, .value = trim(raw[sep + 1 ..]) };
    }

    fn isCustom(self: DeclarationEntry) bool {
        return std.mem.startsWith(u8, self.name, "--");
    }
};

/// Select between two conservative immutable value profiles using actual
/// declaration boundaries. This hint has no cascade, selector or box
/// authority; the existing parser still validates every retained rule.
pub noinline fn recoveredPassiveBoxlessCandidate(source: []const u8) bool {
    if (source.len > max_source or std.ascii.findIgnoreCase(source, "contents") == null) return false;
    var found = false;
    var rest = betweenRules(source) catch return false;
    while (rest.len != 0) {
        const boundary = @import("rule_boundary.zig").find(rest) catch return false;
        var entries: DeclarationEntries = .{ .rest = rest[boundary.open + 1 .. boundary.close] };
        while (entries.next() catch return false) |raw| {
            const entry = DeclarationEntry.split(raw) catch return false;
            // Never select this alternative for a containment document.
            if (std.ascii.eqlIgnoreCase(entry.name, "contain") or
                std.ascii.startsWithIgnoreCase(entry.name, "contain-intrinsic-") or
                std.ascii.eqlIgnoreCase(entry.name, "content-visibility") or
                std.ascii.eqlIgnoreCase(entry.name, "overflow-clip-margin")) return false;
            if (!std.ascii.eqlIgnoreCase(entry.name, "display")) continue;
            var value = entry.value;
            if (vars.importantAt(value) catch return false) |bang| {
                if (!std.ascii.eqlIgnoreCase(trim(value[bang + 1 ..]), "important")) continue;
                value = trim(value[0..bang]);
            }
            found = found or std.ascii.eqlIgnoreCase(value, "contents");
        }
        rest = betweenRules(rest[boundary.close + 1 ..]) catch return false;
    }
    return found;
}

const HorizontalLogicalSizing = @import("horizontal_logical_sizing.zig");
const StaticIdentity = enum { text_size_adjust, tap_highlight_color, horizontal_writing_mode };

fn staticIdentity(name: []const u8, standard_adjust: bool) ?StaticIdentity {
    if (std.ascii.eqlIgnoreCase(name, "writing-mode")) return .horizontal_writing_mode;
    if (standard_adjust and std.ascii.eqlIgnoreCase(name, "text-size-adjust")) return .text_size_adjust;
    if (std.ascii.eqlIgnoreCase(name, "-webkit-text-size-adjust")) return .text_size_adjust;
    if (std.ascii.eqlIgnoreCase(name, "-webkit-tap-highlight-color")) return .tap_highlight_color;
    return null;
}

/// This renderer never auto-inflates text or dispatches/presents touch-tap
/// highlights. These exact authored values preserve that already constrained
/// behavior. Neither declaration turns on the broader CSS capability.
fn checkStaticIdentity(identity: StaticIdentity, raw: []const u8) ParseError!void {
    const bang = FontFamily.declarationDelimiter(raw, '!') catch |err| return fontBoundaryError(err);
    if (bang != raw.len and !FontFamily.isImportant(raw[bang + 1 ..])) return error.UnsupportedValue;
    const token = LineHeight.singleToken(raw[0..bang]) catch return error.UnsupportedValue;
    const preserves_frame = switch (identity) {
        // In this non-inflating profile, explicit none and explicit 100%
        // leave the authored font unchanged. Auto and other factors are
        // not evidence for a font, alias or @supports capability.
        .text_size_adjust => std.ascii.eqlIgnoreCase(token, "100%") or std.ascii.eqlIgnoreCase(token, "none"),
        .tap_highlight_color => std.ascii.eqlIgnoreCase(token, "transparent"),
        // The normal layout only knows horizontal-tb, whether inherited,
        // defaulted or explicit. Check all admitted declarations so a late
        // source, var() or CSS-wide winner cannot silently rotate the axes.
        .horizontal_writing_mode => HorizontalLogicalSizing.preservesMode(token),
    };
    if (!preserves_frame) return error.UnsupportedValue;
}

fn initialOutline(comptime field: []const u8) @FieldType(Style, field) {
    if (comptime std.mem.eql(u8, field, "outline_width")) return Outline.Length.medium;
    if (comptime std.mem.eql(u8, field, "outline_offset")) return Outline.Length.zero;
    if (comptime std.mem.eql(u8, field, "outline_style")) return .none;
    if (comptime std.mem.eql(u8, field, "outline_color")) return .{ .color = .current_color };
    unreachable;
}

fn isOutlineLength(comptime field: []const u8) bool {
    return std.mem.eql(u8, field, "outline_width") or std.mem.eql(u8, field, "outline_offset");
}

fn outlineExpression(raw: []const u8) ParseError!font.Expression {
    // There is no percentage basis for either outline longhand, even if
    // arithmetic would later cancel that term. Only resolve font/physical
    // lengths; a nonzero viewport dependency still fails closed.
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        if (std.mem.startsWith(u8, raw[i..], "/*")) {
            i = (std.mem.indexOfPos(u8, raw, i + 2, "*/") orelse return error.InvalidSyntax) + 1;
        } else if (raw[i] == '%') return error.InvalidSyntax;
    }
    return font.parseOutlineLength(raw) catch |err| switch (err) {
        error.InvalidSyntax => error.InvalidSyntax,
        else => error.UnsupportedValue,
    };
}

fn isOutlineField(comptime field: []const u8) bool {
    return std.mem.startsWith(u8, field, "outline_");
}

fn putOutline(decs: *Declarations, value: []const u8, important: bool) ParseError!void {
    const fields = .{ "outline_width", "outline_style", "outline_color" };
    if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset") or std.ascii.eqlIgnoreCase(value, "revert")) {
        inline for (fields) |f| try putLonghand(decs, f, fieldIndex(f), value, false, important);
        return;
    }
    var width: ?Outline.Length = null;
    var width_math: ?[]const u8 = null;
    var stroke: ?Outline.Stroke = null;
    var color: ?ColumnRuleColor = null;
    var tokens: Visual.Tokens = .{ .raw = value };
    while (try tokens.next()) |token| {
        if (Outline.Stroke.parse(token)) |v| {
            if (stroke != null) return error.InvalidSyntax;
            stroke = v;
        } else if (LineHeight.startsCalc(token)) {
            if (width != null or width_math != null) return error.InvalidSyntax;
            _ = try outlineExpression(token);
            width_math = token;
        } else if (Visual.borderWidth(token)) |v| {
            if (width != null or width_math != null) return error.InvalidSyntax;
            width = .{ .source = v };
        } else {
            if (color != null) return error.InvalidSyntax;
            if (font.parse(token)) |_| return error.InvalidSyntax;
            color = try parseBorderColor(token);
        }
    }
    // Publish no component until every token has been checked. Width math
    // uses the same deferred resolution as outline-width; offset is not
    // a shorthand component and stays at its previous cascade winner.
    if (width_math) |raw|
        decs.putDeferred("outline_width", fieldIndex("outline_width"), .{ .outline_math = raw }, important)
    else
        decs.put("outline_width", fieldIndex("outline_width"), width orelse Outline.Length.medium, important);
    decs.put("outline_style", fieldIndex("outline_style"), stroke orelse Outline.Stroke.none, important);
    decs.put("outline_color", fieldIndex("outline_color"), color orelse ColumnRuleColor{ .color = .current_color }, important);
}

fn parseDeclarations(body: []const u8) ParseError!Declarations {
    return parseDeclarationsWithStorage(body, null, false, max_compact_ordinary_declarations, false, false);
}

fn containerLength(raw: []const u8) ?ContainerLength {
    const value = LineHeight.singleToken(raw) catch return null;
    for ([_]struct { []const u8, ContainerAxis }{
        .{ "cqw", .inline_axis }, .{ "cqi", .inline_axis },
        .{ "cqh", .block_axis },  .{ "cqb", .block_axis },
        .{ "cqmin", .min_axis },  .{ "cqmax", .max_axis },
    }) |unit| {
        if (value.len <= unit[0].len or !std.ascii.eqlIgnoreCase(value[value.len - unit[0].len ..], unit[0])) continue;
        const units = font.number(value[0 .. value.len - unit[0].len]) orelse return null;
        if (units < 0 or units > 32768) return null;
        return .{ .axis = unit[1], .units = units };
    }
    return null;
}

/// First-frame containment only permits inline definite pixel heights. The
/// actual inline declaration still enters normal cascade ordering.
pub fn definiteInlineHostHeight(raw: []const u8) bool {
    var entries: DeclarationEntries = .{ .rest = raw };
    const first = (entries.next() catch return false) orelse return false;
    const entry = DeclarationEntry.split(first) catch return false;
    if (!std.ascii.eqlIgnoreCase(entry.name, "height")) return false;
    if ((entries.next() catch return false) != null) return false;
    const height = parseLonghand("height", entry.value) catch return false;
    return height == .px;
}

const BoundedListStyle = struct { kind: ListStyle = .disc, position: ListStylePosition = .outside };

fn parseBoundedListStyle(value: []const u8) ParseError!BoundedListStyle {
    var words: @import("visual_values.zig").Tokens = .{ .raw = value };
    var out: BoundedListStyle = .{};
    var kind = false;
    var position = false;
    var none: u8 = 0;
    var total: u8 = 0;
    while (try words.next()) |word| {
        total += 1;
        if (total > 3) return error.UnsupportedValue;
        if (std.ascii.eqlIgnoreCase(word, "none")) {
            none += 1;
        } else if (keyword(word, ListStyle, &.{ .{ "disc", .disc }, .{ "circle", .circle }, .{ "decimal", .decimal }, .{ "square", .square } })) |parsed| {
            if (kind) return error.UnsupportedValue;
            out.kind = parsed;
            kind = true;
        } else |_| if (parseLonghand("list_style_position", word)) |parsed| {
            if (position) return error.UnsupportedValue;
            out.position = parsed;
            position = true;
        } else |_| return error.UnsupportedValue;
    }
    if (total == 0 or none > (if (kind) @as(u8, 1) else 2)) return error.UnsupportedValue;
    if (none != 0 and !kind) out.kind = .none;
    return out;
}

fn chromiumUnrecognizedTextDecoration(name: []const u8) bool {
    return std.ascii.eqlIgnoreCase(name, "-webkit-text-decoration") or
        std.ascii.eqlIgnoreCase(name, "-webkit-text-decoration-color");
}

fn parseLogicalEdgePair(raw: []const u8) ParseError![2][]const u8 {
    var tokens: Visual.Tokens = .{ .raw = raw };
    const first = (try tokens.next()) orelse return error.UnsupportedValue;
    const second = (try tokens.next()) orelse first;
    if (try tokens.next() != null) return error.UnsupportedValue;
    return .{ first, second };
}

fn putLogicalEdgePair(declarations: *Declarations, comptime fields: [2][]const u8, raw: []const u8, deferred: bool, important: bool) ParseError!void {
    if (deferred) {
        inline for (fields, 0..) |field, i|
            declarations.putDeferred(field, comptime fieldIndex(field), .{ .logical_edge_pair = .{ .raw = raw, .end = i == 1 } }, important);
        return;
    }
    const pair: [2][]const u8 = if (std.ascii.eqlIgnoreCase(raw, "inherit") or std.ascii.eqlIgnoreCase(raw, "initial") or std.ascii.eqlIgnoreCase(raw, "unset")) .{ raw, raw } else try parseLogicalEdgePair(raw);
    inline for (fields, 0..) |field, i| try putLonghand(declarations, field, comptime fieldIndex(field), pair[i], false, important);
}

/// The CSSOM list transpose has larger temporary buffers than ordinary
/// declarations. Enter that stack frame only for an actual animation.
noinline fn putAnimationName(declarations: *Declarations, value: []const u8, important: bool, shorthand: bool, inherits: bool) ParseError!void {
    const effect_index = comptime fieldIndex("animation_effect");
    const source_index = comptime fieldIndex("initial_animation");
    const delay_index = comptime fieldIndex("animation_delay");
    const duration_index = comptime fieldIndex("animation_duration");
    const play_index = comptime fieldIndex("animation_play");
    if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
        try putLonghand(declarations, "animation_effect", effect_index, value, false, important);
        try putLonghand(declarations, "initial_animation", source_index, value, false, important);
        if (shorthand) {
            try putLonghand(declarations, "animation_delay", delay_index, value, false, important);
            try putLonghand(declarations, "animation_duration", duration_index, value, false, important);
            try putLonghand(declarations, "animation_play", play_index, value, false, important);
        }
        return;
    }
    const names = if (shorthand) names: {
        const bits = cssom_values.timelineComponents("animation", value) catch return error.UnsupportedValue;
        declarations.put("animation_delay", delay_index, try AnimationDelay.parse(bits[2].slice()), important);
        // The original receive path used this shorthand duration directly.
        // Keep default/scroll timelines unsampled where it is not numeric.
        const duration = AnimationDelay.parseFor(bits[0].slice(), "animation-duration") catch AnimationDelay{};
        declarations.put("animation_duration", duration_index, duration, important);
        declarations.put("animation_play", play_index, @as(AnimationPlay, if (std.mem.eql(u8, bits[6].slice(), "paused")) .paused else .running), important);
        declarations.put("initial_animation", source_index, value, important);
        break :names bits[7];
    } else names: {
        declarations.put("initial_animation", source_index, @as([]const u8, ""), important);
        break :names switch (cssom_values.specified("animation-name", value)) {
            .valid => |item| item,
            else => return error.UnsupportedValue,
        };
    };
    if (names.len == 0) return error.UnsupportedValue;
    var parts = std.mem.splitScalar(u8, names.slice(), ',');
    while (parts.next()) |part| {
        if (!std.ascii.eqlIgnoreCase(trim(part), "none")) {
            declarations.put("animation_effect", effect_index, AnimationEffect.possible, important);
            return;
        }
    }
    declarations.put("animation_effect", effect_index, AnimationEffect.none, important);
}

noinline fn sampleInitialAnimation(raw: []const u8, sampler: InitialKeyframeSampler) ?Translate.Value {
    const bits = cssom_values.timelineComponents("animation", raw) catch return null;
    const name = bits[7].slice();
    if (name.len == 0 or name.len > 48 or std.mem.indexOfScalar(u8, name, ',') != null or
        !std.mem.eql(u8, bits[3].slice(), "infinite") or
        !std.mem.eql(u8, bits[4].slice(), "normal") or
        !std.mem.eql(u8, bits[5].slice(), "none") or
        !std.mem.eql(u8, bits[1].slice(), "linear") or
        !std.mem.endsWith(u8, bits[0].slice(), "s")) return null;
    const duration = AnimationDelay.parse(bits[0].slice()) catch return null;
    if (duration.len != 1 or duration.seconds[0] <= 0) return null;
    return sampler.transform(sampler.ctx, name);
}

fn parseDeclarationsWithStorage(body: []const u8, custom_storage: ?[]vars.Input, containers: bool, ordinary_limit: usize, standard_adjust: bool, first_frame_transitions: bool) ParseError!Declarations {
    return parseDeclarationsWithStorageFor(body, custom_storage, containers, ordinary_limit, standard_adjust, first_frame_transitions, .legacy);
}

fn putIntrinsicSize(declarations: *Declarations, value: []const u8, important: bool) ParseError!void {
    const fields = .{ "contain_intrinsic_width", "contain_intrinsic_height" };
    if (FontShorthand.exactWord(value, "initial inherit unset revert revert-layer")) {
        inline for (fields) |field|
            try putLonghand(declarations, field, comptime fieldIndex(field), value, false, important);
        return;
    }
    var tokens = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
    var sizes: [2]IntrinsicHeight = undefined;
    var count: usize = 0;
    while (tokens.next()) |first| {
        if (count == sizes.len) return error.UnsupportedValue;
        const remembered = std.ascii.eqlIgnoreCase(first, "auto");
        const fallback = if (remembered) tokens.next() orelse return error.UnsupportedValue else first;
        sizes[count] = .{ .remembered = remembered, .fallback_px = if (std.ascii.eqlIgnoreCase(fallback, "none")) null else try pixels(fallback, true) };
        count += 1;
    }
    if (count == 0) return error.UnsupportedValue;
    if (count == 1) sizes[1] = sizes[0];
    inline for (fields, 0..) |field, index|
        declarations.put(field, comptime fieldIndex(field), sizes[index], important);
}

fn provablyInvalidCaptureDeclaration(name: []const u8, value: []const u8) bool {
    // Apply normal CSS declaration recovery only when the independent
    // specified-CSSOM grammar can prove invalidity for one literal ident.
    // Quoted tags, functions, escapes and engine prefixes keep the
    // ordinary native supported/unsupported checks.
    if (value.len == 0 or value.len > 48 or !std.ascii.isAlphabetic(value[0])) return false;
    for (value[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return false;
    const font_tag = std.ascii.eqlIgnoreCase(name, "font-feature-settings");
    const width_limit = std.ascii.eqlIgnoreCase(name, "min-width") or std.ascii.eqlIgnoreCase(name, "max-width");
    if (!font_tag and !width_limit) return false;
    // CSS Sizing 4's contain keyword is meaningful even if this reference
    // CSSOM/used-value subsystem cannot implement it yet.
    if (width_limit and std.ascii.eqlIgnoreCase(value, "contain")) return false;
    return cssom_values.specified(name, value) == .invalid;
}

const synthesis_axes = .{
    .{ "weight", "font_synthesis_weight", "font-synthesis-weight" },
    .{ "style", "font_synthesis_style", "font-synthesis-style" },
    .{ "small_caps", "font_synthesis_small_caps", "font-synthesis-small-caps" },
};
const DeclarationPolicy = enum {
    legacy,
    initial_size_containment,
    recovered_passive_clip,
    recovered_size_and_clip,
    recovered_size_and_boxless,
    capture,
    capture_synthesis,
    capture_shape_modes,
    capture_list_display,
    capture_shape_list_display,
    capture_fit_list_display,
    capture_fit_shape_list_display,
    capture_vectors,
    capture_passive_block_fit,
    integral_svg_mask,
    neutral_grayscale_probe,
    fn checkedCapture(self: DeclarationPolicy) bool {
        return self == .capture or self.hasOrdinaryListDisplay() or self.acceptsSynthesis();
    }
    fn acceptsSynthesis(self: DeclarationPolicy) bool {
        return self == .capture_synthesis or self.hasShapeRendering();
    }

    fn hasShapeRendering(self: DeclarationPolicy) bool {
        return self == .capture_shape_modes or self == .capture_shape_list_display or self == .capture_fit_shape_list_display or self.hasVectorHints();
    }

    fn hasOrdinaryListDisplay(self: DeclarationPolicy) bool {
        return self == .capture_list_display or self == .capture_shape_list_display or self.independentFitHeight() or self.hasVectorHints();
    }

    fn independentFitHeight(self: DeclarationPolicy) bool {
        return self == .capture_fit_list_display or self == .capture_fit_shape_list_display;
    }

    fn initialSizeContainment(self: DeclarationPolicy) bool {
        return self == .initial_size_containment or self == .recovered_size_and_clip or self == .recovered_size_and_boxless;
    }

    fn passiveOverflowClip(self: DeclarationPolicy) bool {
        return self == .recovered_passive_clip or self == .recovered_size_and_clip;
    }

    fn allowsLiteralBoxless(self: DeclarationPolicy) bool {
        return self == .recovered_size_and_boxless or self.checkedCapture();
    }
    fn forInline(self: DeclarationPolicy) DeclarationPolicy {
        return switch (self) {
            .capture_fit_list_display => .capture_list_display,
            .capture_fit_shape_list_display => .capture_shape_list_display,
            .initial_size_containment, .recovered_size_and_boxless => .legacy,
            .recovered_size_and_clip => .recovered_passive_clip,
            else => self,
        };
    }

    fn hasVectorHints(self: DeclarationPolicy) bool {
        return self == .capture_vectors or self == .capture_passive_block_fit;
    }
};

fn parseScopedSynthesis(declarations: *Declarations, name: []const u8, value: []const u8, important: bool, contains_var: bool, policy: DeclarationPolicy) ParseError!bool {
    if (std.ascii.eqlIgnoreCase(name, "font-synthesis")) {
        if (!policy.acceptsSynthesis() or contains_var) return error.UnsupportedProperty;
        const parsed = FontSynthesis.parseShorthand(value) catch return error.UnsupportedValue;
        inline for (synthesis_axes) |axis| {
            const field = axis[1];
            const slot = comptime fieldIndex(field);
            switch (parsed) {
                .inherit => declarations.putInherit(field, slot, important),
                .initial => declarations.put(field, slot, FontSynthesis.Mode.auto, important),
                .literal => |v| declarations.put(field, slot, @field(v, axis[0]), important),
            }
        }
        return true;
    }
    inline for (synthesis_axes) |axis| {
        if (std.ascii.eqlIgnoreCase(name, axis[2])) {
            if (!policy.acceptsSynthesis() or contains_var) return error.UnsupportedProperty;
            const field = axis[1];
            const slot = comptime fieldIndex(field);
            const parsed = FontSynthesis.parseLonghand(value) catch return error.UnsupportedValue;
            switch (parsed) {
                .inherit => declarations.putInherit(field, slot, important),
                .initial => declarations.put(field, slot, FontSynthesis.Mode.auto, important),
                .literal => |v| declarations.put(field, slot, v, important),
            }
            return true;
        }
    }
    return false;
}

fn parseDeclarationsWithStorageFor(body: []const u8, custom_storage: ?[]vars.Input, containers: bool, ordinary_limit: usize, standard_adjust: bool, first_frame_transitions: bool, policy: DeclarationPolicy) ParseError!Declarations {
    return parseDeclarationsWithValueAuthority(body, custom_storage, containers, ordinary_limit, standard_adjust, first_frame_transitions, policy, .{});
}

fn parseDeclarationsWithValueAuthority(body: []const u8, custom_storage: ?[]vars.Input, containers: bool, ordinary_limit: usize, standard_adjust: bool, first_frame_transitions: bool, policy: DeclarationPolicy, value_authority: CaptureValueAuthority) ParseError!Declarations {
    var declarations: Declarations = undefined;
    try parseDeclarationsIntoFor(&declarations, body, custom_storage, containers, ordinary_limit, standard_adjust, first_frame_transitions, policy, false, value_authority);
    return declarations;
}

noinline fn parseOrdinaryFront(declarations: *Declarations, name: []const u8, value: []const u8, deferred: bool, important: bool, containers: bool, standard_adjust: bool, first_frame_transitions: bool, checked_capture_values: bool) ParseError!bool {
    @setEvalBranchQuota(24000);
    // Opera's obsolete prefix is not recognized by the reference
    // browser and must not override the modern property, even !important.
    if (std.ascii.eqlIgnoreCase(name, "-o-object-fit")) {
        if (deferred) return error.UnsupportedValue;
        _ = try parseLonghand("object_fit", value);
        return true;
    }
    if (first_frame_transitions) {
        if (PassiveTransition.property(name)) |transition| {
            if (declarations.initial_transition_count == 16) return error.DeclarationLimit;
            if (!PassiveTransition.provesSyntax(transition, value)) return error.UnsupportedValue;
            declarations.initial_transition_count += 1;
            return true;
        }
    }
    // The pinned reference rejects the obsolete WebKit spelling.
    // Never turn it into a cascade override of the standard property.
    if (standard_adjust and std.ascii.eqlIgnoreCase(name, "-webkit-backdrop-filter")) {
        if (!deferred) _ = try parseBackdropFilter(value);
        return true;
    }
    if (!deferred and try definitelyInvalidBoxSize(name, value)) return true;
    const inherits = std.ascii.eqlIgnoreCase(value, "inherit");
    if (standard_adjust and !deferred and std.ascii.eqlIgnoreCase(name, "color")) {
        if (translucentHslForeground(value)) |color| {
            declarations.putDeferred("color", comptime fieldIndex("color"), .{ .stock_foreground = color }, important);
            return true;
        }
        if (@import("rgb.zig").analyze(value)) |ink| {
            // Already-proven invisible colors retain their legacy parser
            // path. Only new nonopaque foregrounds need the stock proof.
            if (ink == .translucent and invisibleText(value, .{}) == null) {
                const color = try translucentForeground(value);
                declarations.putDeferred("color", comptime fieldIndex("color"), .{ .stock_foreground = color }, important);
                return true;
            }
        }
    }
    if (!deferred and std.ascii.eqlIgnoreCase(name, "box-shadow") and invalidNoneShadowList(value)) return true;
    if (standard_adjust and !deferred and std.ascii.eqlIgnoreCase(name, "box-shadow") and
        !inherits and !std.ascii.eqlIgnoreCase(value, "initial") and !std.ascii.eqlIgnoreCase(value, "unset"))
    {
        declarations.put("box_shadow", comptime fieldIndex("box_shadow"), try boxShadow(value, true), important);
        return true;
    }
    // This is an internal relevance bit, not an author CSS property.
    if (std.ascii.eqlIgnoreCase(name, "animation-effect") or
        std.ascii.eqlIgnoreCase(name, "animation-play") or std.ascii.eqlIgnoreCase(name, "initial-animation")) return error.UnsupportedProperty;
    if (std.ascii.eqlIgnoreCase(name, "transform-origin")) {
        if (deferred or inherits) return error.UnsupportedValue;
        const origin = if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
            TransformOrigin.Value.center
        else
            try TransformOrigin.Value.parse(value);
        declarations.put("transform_origin", comptime fieldIndex("transform_origin"), origin, important);
        return true;
    }
    const animation_shorthand = std.ascii.eqlIgnoreCase(name, "animation");
    if (std.ascii.eqlIgnoreCase(name, "animation-play-state")) {
        if (deferred) return error.UnsupportedValue;
        const pi = comptime fieldIndex("animation_play");
        if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
            try putLonghand(declarations, "animation_play", pi, value, false, important);
        } else {
            const play: AnimationPlay = if (std.ascii.eqlIgnoreCase(value, "paused")) .paused else if (std.ascii.eqlIgnoreCase(value, "running")) .running else return error.UnsupportedValue;
            declarations.put("animation_play", pi, play, important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "animation-duration")) {
        if (!checked_capture_values or deferred) return error.UnsupportedProperty;
        const di = comptime fieldIndex("animation_duration");
        if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
            try putLonghand(declarations, "animation_duration", di, value, false, important);
        } else {
            declarations.put("animation_duration", di, try AnimationDelay.parseFor(value, "animation-duration"), important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "animation-delay")) {
        if (!standard_adjust and !checked_capture_values) return error.UnsupportedProperty;
        const di = comptime fieldIndex("animation_delay");
        if (deferred) {
            declarations.putDeferred("animation_delay", di, .{ .variable = value }, important);
        } else if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
            try putLonghand(declarations, "animation_delay", di, value, false, important);
        } else {
            declarations.put("animation_delay", di, try AnimationDelay.parse(value), important);
        }
        return true;
    }
    if (animation_shorthand or std.ascii.eqlIgnoreCase(name, "animation-name")) {
        if (!standard_adjust) return error.UnsupportedProperty;
        if (deferred) return error.UnsupportedValue;
        try putAnimationName(declarations, value, important, animation_shorthand, inherits);
        return true;
    }
    if (!containers and std.ascii.eqlIgnoreCase(name, "container-type")) return error.UnsupportedProperty;
    if (containers and !deferred and (std.ascii.eqlIgnoreCase(name, "margin-bottom") or std.ascii.eqlIgnoreCase(name, "margin-block-end"))) {
        const token = LineHeight.singleToken(value) catch return error.UnsupportedValue;
        if (token.len > 3 and std.ascii.eqlIgnoreCase(token[token.len - 3 ..], "cqw")) {
            const n = font.number(token[0 .. token.len - 3]) orelse return error.UnsupportedValue;
            const quantized: f32 = @floatCast(n);
            if (n < 0 or n > 32768 or n != @as(f64, quantized)) return error.UnsupportedValue;
            if (std.ascii.eqlIgnoreCase(name, "margin-bottom"))
                declarations.put("margin_bottom", fieldIndex("margin_bottom"), MarginLength{ .cqw = quantized }, important)
            else
                declarations.put("margin_block_end", fieldIndex("margin_block_end"), MarginLength{ .cqw = quantized }, important);
            return true;
        }
    }
    if (containers and !deferred and std.ascii.eqlIgnoreCase(name, "height")) {
        if (containerLength(value)) |cq| {
            declarations.put("height", fieldIndex("height"), Height{ .container_length = cq }, important);
            return true;
        }
    }
    if (std.ascii.eqlIgnoreCase(name, "font")) {
        if (deferred) return error.UnsupportedValue;
        try putFontShorthand(declarations, value, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "all")) {
        if (!inherits) return error.UnsupportedValue;
        // The shorthand excludes direction, unicode-bidi, and custom properties.
        inline for (style_fields, 0..) |field, index| {
            if (comptime std.mem.eql(u8, field, "direction")) {
                // No cascade slot.
            } else if (comptime std.mem.eql(u8, field, "text_decoration_line"))
                try putDecoration(declarations, "inherit", false, false, important)
            else
                declarations.putInherit(field, index, important);
        }
        declarations.borders.add(.{ .group = .full }, "inherit", false, important, false, declarations.source_declaration);
        declarations.borders.all_inherit = true;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "outline")) {
        if (deferred) return error.UnsupportedValue;
        putOutline(declarations, value, important) catch |err| switch (err) {
            error.InvalidSyntax => {},
            else => return err,
        };
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "border-radius")) {
        const css_wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const recipe = if (deferred or css_wide) null else try PaintRadius.shorthand(value);
        inline for (corner_fields, 0..) |field, ci| {
            const index = comptime fieldIndex(field);
            if (deferred) {
                declarations.putDeferred(field, index, .{ .radius_shorthand = value }, important);
            } else if (recipe) |r| {
                declarations.put(field, index, r[ci], important);
            } else try putLonghand(declarations, field, index, value, false, important);
        }
        return true;
    }
    return false;
}

noinline fn parseOrdinaryLayout(declarations: *Declarations, name: []const u8, value: []const u8, deferred: bool, important: bool) ParseError!bool {
    @setEvalBranchQuota(24000);
    const inherits = std.ascii.eqlIgnoreCase(value, "inherit");
    if (std.ascii.eqlIgnoreCase(name, "column-rule") or std.ascii.eqlIgnoreCase(name, "row-rule") or std.ascii.eqlIgnoreCase(name, "rule")) {
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const components = if (deferred or wide) null else try parseBorder(.{ .group = .full }, value);
        inline for (.{ "column", "row" }) |axis| {
            if (std.ascii.eqlIgnoreCase(name, axis ++ "-rule") or std.ascii.eqlIgnoreCase(name, "rule")) {
                inline for (.{ "width", "style", "color" }) |component| {
                    const field = axis ++ "_rule_" ++ component;
                    const index = comptime fieldIndex(field);
                    if (deferred) {
                        declarations.putDeferred(field, index, .{ .gap_rule_shorthand = value }, important);
                    } else if (components) |c| {
                        if (c != .edges) return error.UnsupportedValue;
                        const draft = c.edges[0];
                        if (comptime std.mem.eql(u8, component, "width"))
                            declarations.putDeferred(field, index, .{ .length = draft.width }, important)
                        else if (comptime std.mem.eql(u8, component, "style"))
                            declarations.put(field, index, draft.style, important)
                        else
                            declarations.put(field, index, columnRuleFromDraft(draft.color), important);
                    } else try putLonghand(declarations, field, index, value, false, important);
                }
            }
        }
        return true;
    }
    inline for (.{ "width", "style", "color" }) |component| {
        if (std.ascii.eqlIgnoreCase(name, "rule-" ++ component)) {
            inline for (.{ "column", "row" }) |axis| {
                const field = axis ++ "_rule_" ++ component;
                try putLonghand(declarations, field, comptime fieldIndex(field), value, deferred, important);
            }
            return true;
        }
    }
    if (std.ascii.eqlIgnoreCase(name, "columns")) {
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const pair = if (deferred or wide) null else Columns.shorthand(value) catch |err| switch (err) {
            error.InvalidSyntax => return true,
            else => return err,
        };
        inline for (.{ "column_count", "column_width" }) |field| {
            const index = comptime fieldIndex(field);
            if (deferred) declarations.putDeferred(field, index, .{ .columns_shorthand = value }, important) else {
                const component = if (pair) |p| (if (comptime std.mem.eql(u8, field, "column_count")) p.count else p.width) else value;
                try putLonghand(declarations, field, index, component, false, important);
            }
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "grid")) {
        if (deferred) return error.UnsupportedValue;
        const shorthand = @import("grid_shorthand.zig");
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const expanded = if (wide) null else try shorthand.expand(value);
        inline for (@typeInfo(shorthand.Expansion).@"struct".field_names) |field| {
            const index = comptime fieldIndex(field);
            if (expanded) |tracks|
                declarations.put(field, index, @field(tracks, field), important)
            else
                try putLonghand(declarations, field, index, value, false, important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "grid-template")) {
        if (deferred) return error.UnsupportedValue;
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const none = std.ascii.eqlIgnoreCase(value, "none");
        const slash = if (wide or none) null else std.mem.indexOfScalar(u8, value, '/') orelse return error.UnsupportedValue;
        try putLonghand(declarations, "grid_template_areas", comptime fieldIndex("grid_template_areas"), if (wide) value else "none", false, important);
        inline for (.{ "grid_template_rows", "grid_template_columns" }, 0..) |field, axis| {
            const index = comptime fieldIndex(field);
            if (wide) try putLonghand(declarations, field, index, value, false, important) else {
                const component = if (slash) |pos| (if (axis == 0) value[0..pos] else value[pos + 1 ..]) else value;
                declarations.put(field, index, try Grid.List.parse(component), important);
            }
        }
        return true;
    }
    const grid_column = std.ascii.eqlIgnoreCase(name, "grid-column");
    const grid_row = std.ascii.eqlIgnoreCase(name, "grid-row");
    const grid_area = std.ascii.eqlIgnoreCase(name, "grid-area");
    if (grid_column or grid_row or grid_area) {
        if (deferred) return error.UnsupportedValue;
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const indices: []const usize = if (grid_area) &.{ 0, 1, 2, 3 } else if (grid_column) &.{ 1, 3 } else &.{ 0, 2 };
        const values = if (wide) [4]Grid.Line{ .auto, .auto, .auto, .auto } else try Grid.shorthand(value, indices.len);
        inline for (.{ "grid_row_start", "grid_column_start", "grid_row_end", "grid_column_end" }, 0..) |field, fi| {
            for (indices, 0..) |index, vi| {
                if (index != fi) continue;
                const grid_index = comptime fieldIndex(field);
                if (wide) {
                    try putLonghand(declarations, field, grid_index, value, false, important);
                } else {
                    declarations.put(field, grid_index, values[vi], important);
                }
            }
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "overflow")) {
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const pair = if (deferred or wide) null else try overflowPair(value);
        inline for (.{ "overflow_x", "overflow_y" }, 0..) |field, axis| {
            const index = comptime fieldIndex(field);
            if (deferred)
                declarations.putDeferred(field, index, .{ .overflow_shorthand = value }, important)
            else if (pair) |values|
                declarations.put(field, index, values[axis], important)
            else
                try putLonghand(declarations, field, index, value, false, important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "place-self")) {
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const pair = if (deferred or wide) null else try placeSelfPair(value);
        inline for (.{ "align_self", "justify_self" }, 0..) |field, axis| {
            const index = comptime fieldIndex(field);
            if (deferred)
                declarations.putDeferred(field, index, .{ .place_self = value }, important)
            else if (pair) |values|
                declarations.put(field, index, values[axis], important)
            else
                try putLonghand(declarations, field, index, value, false, important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "place-content")) {
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const pair = if (deferred or wide) null else try placeContentPair(value);
        inline for (.{ "align_content", "justify_content" }, 0..) |field, axis| {
            const index = comptime fieldIndex(field);
            if (deferred)
                declarations.putDeferred(field, index, .{ .place_content = value }, important)
            else if (pair) |values|
                declarations.put(field, index, values[axis], important)
            else
                try putLonghand(declarations, field, index, value, false, important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "flex")) {
        if (!deferred and Flex.invalidUnitlessBasis(value)) return true;
        inline for (.{ "flex_grow", "flex_shrink", "flex_basis" }) |field| {
            const index = comptime fieldIndex(field);
            if (deferred) {
                declarations.putDeferred(field, index, .{ .flex_shorthand = value }, important);
            } else if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
                try putLonghand(declarations, field, index, value, false, important);
            } else {
                const sizing = try Flex.sizing(value);
                const result = if (comptime std.mem.eql(u8, field, "flex_grow")) sizing.grow else if (comptime std.mem.eql(u8, field, "flex_shrink")) sizing.shrink else sizing.basis;
                if (comptime std.mem.eql(u8, field, "flex_basis")) {
                    if (sizing.deferred_basis) |length|
                        declarations.putDeferred(field, index, .{ .length = length }, important)
                    else
                        declarations.put(field, index, result, important);
                } else declarations.put(field, index, result, important);
            }
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "gap") or std.ascii.eqlIgnoreCase(name, "flex-flow")) {
        if (std.ascii.eqlIgnoreCase(name, "gap")) {
            const row = comptime fieldIndex("row_gap");
            const column = comptime fieldIndex("column_gap");
            if (deferred) {
                declarations.putDeferred("row_gap", row, .{ .gap_shorthand = value }, important);
                declarations.putDeferred("column_gap", column, .{ .gap_shorthand = value }, important);
            } else {
                const tokens = try Flex.gaps(value);
                if (!gapCssWide(value)) {
                    // Validate both axes before either declaration enters
                    // the cascade; the shorthand cannot half apply.
                    for ([_][]const u8{ tokens.row, tokens.column }) |component| {
                        _ = GapComponent.parse(component) catch |err| switch (err) {
                            error.InvalidSyntax => break,
                            error.UncertifiedComputedValue => return error.UnsupportedValue,
                            else => return err,
                        };
                    } else {
                        try putLonghand(declarations, "row_gap", row, tokens.row, false, important);
                        try putLonghand(declarations, "column_gap", column, tokens.column, false, important);
                    }
                } else {
                    try putLonghand(declarations, "row_gap", row, tokens.row, false, important);
                    try putLonghand(declarations, "column_gap", column, tokens.column, false, important);
                }
            }
        } else {
            const direction = comptime fieldIndex("flex_direction");
            const wrap = comptime fieldIndex("flex_wrap");
            if (deferred) {
                declarations.putDeferred("flex_direction", direction, .{ .flex_flow = value }, important);
                declarations.putDeferred("flex_wrap", wrap, .{ .flex_flow = value }, important);
            } else if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
                try putLonghand(declarations, "flex_direction", direction, value, false, important);
                try putLonghand(declarations, "flex_wrap", wrap, value, false, important);
            } else {
                const selected = try Flex.flow(value);
                declarations.put("flex_direction", direction, selected.direction, important);
                declarations.put("flex_wrap", wrap, selected.wrap, important);
            }
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "text-decoration")) {
        try putDecoration(declarations, value, true, deferred, important);
        return true;
    }
    if (Visual.property(name)) |property| {
        if (!deferred and definitelyInvalidBorder(property, value)) return true;
        const legacy = try legacyBorder(declarations, property, value, deferred, important);
        if (!deferred) _ = try parseBorder(property, value);
        declarations.borders.add(property, value, deferred, important, !legacy, declarations.source_declaration);
        if (property.group == .full) {
            inline for (.{ "border_image_source", "border_image_slice" }) |field| {
                const index = comptime fieldIndex(field);
                if (inherits and !deferred)
                    declarations.putInherit(field, index, important)
                else
                    declarations.putDeferred(field, index, .{ .border_image_reset = if (deferred) value else "" }, important);
            }
        }
        return true;
    }
    return false;
}

noinline fn parseOrdinaryVisual(declarations: *Declarations, name: []const u8, value: []const u8, deferred: bool, important: bool, standard_adjust: bool, policy: DeclarationPolicy) ParseError!bool {
    const checked_capture_values = policy.checkedCapture();
    @setEvalBranchQuota(24000);
    const inherits = std.ascii.eqlIgnoreCase(value, "inherit");
    if (std.ascii.eqlIgnoreCase(name, "background")) {
        const hosted = if (!deferred and standard_adjust)
            StaticBackground.hostedShorthand(value) catch return error.UnsupportedValue
        else
            null;
        const attachment_index = comptime fieldIndex("background_attachment");
        if (inherits) declarations.putInherit("background_attachment", attachment_index, important) else declarations.putDeferred("background_attachment", attachment_index, .background_attachment_default, important);
        const clip_index = comptime fieldIndex("background_clip");
        if (inherits) declarations.putInherit("background_clip", clip_index, important) else declarations.put("background_clip", clip_index, BackgroundClip.border_box, important);

        inline for (.{ "background_image", "background_position", "background_repeat", "background_size" }) |field| {
            const slot = comptime fieldIndex(field);
            const token: ?[]const u8 = if (hosted) |parts| blk: {
                if (comptime std.mem.eql(u8, field, "background_image")) break :blk parts.image;
                if (comptime std.mem.eql(u8, field, "background_position")) break :blk parts.position;
                if (comptime std.mem.eql(u8, field, "background_repeat")) break :blk parts.repeat;
                if (comptime std.mem.eql(u8, field, "background_size")) break :blk parts.size;
                break :blk null;
            } else null;
            if (token) |part|
                try putLonghand(declarations, field, slot, part, false, important)
            else if (inherits)
                declarations.putInherit(field, slot, important)
            else
                declarations.putDeferred(field, slot, .background_reset, important);
        }

        // Two zero positions specify no image and reset the paint and
        // clip. Apply the transparent winner at ordinary shorthand
        // priority; merely skipping the declaration leaves previous ink.
        // Inert single-host layers retain all four authored components.
        const index = comptime fieldIndex("background_color");
        if (hosted) |parts| {
            try putLonghand(declarations, "background_color", index, parts.color, false, important);
        } else if (!deferred and zeroBackgroundPositions(value)) {
            declarations.put("background_color", index, Color{ .r = 0, .g = 0, .b = 0, .a = 0 }, important);
        } else {
            try putLonghand(declarations, "background_color", index, value, deferred, important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "text-box")) {
        if (deferred) return error.UnsupportedValue;
        const trim_slot = comptime fieldIndex("text_box_trim");
        const edge_slot = comptime fieldIndex("text_box_edge");
        if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
            try putLonghand(declarations, "text_box_trim", trim_slot, value, false, important);
            try putLonghand(declarations, "text_box_edge", edge_slot, value, false, important);
        } else if (std.ascii.eqlIgnoreCase(value, "normal")) {
            declarations.put("text_box_trim", trim_slot, TextBoxTrim.none, important);
            declarations.put("text_box_edge", edge_slot, TextBoxEdge{}, important);
        } else {
            var tokens: Visual.Tokens = .{ .raw = value };
            const first = (try tokens.next()) orelse return error.UnsupportedValue;
            if (textBoxTrim(first)) |trim_value| {
                const rest = trim(value[tokens.index..]);
                declarations.put("text_box_trim", trim_slot, trim_value, important);
                declarations.put("text_box_edge", edge_slot, if (rest.len == 0) TextBoxEdge{} else try textBoxEdge(rest), important);
            } else |_| {
                declarations.put("text_box_trim", trim_slot, TextBoxTrim.both, important);
                declarations.put("text_box_edge", edge_slot, try textBoxEdge(value), important);
            }
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "white-space")) {
        const index = comptime fieldIndex("text_wrap_mode");
        const whitespace_index = comptime fieldIndex("white_space");
        if (!deferred and std.ascii.eqlIgnoreCase(value, "unset")) {
            declarations.putInherit("white_space", whitespace_index, important);
        } else if (!deferred and std.ascii.eqlIgnoreCase(value, "initial")) {
            declarations.put("white_space", whitespace_index, .normal, important);
        } else try putLonghand(declarations, "white_space", whitespace_index, value, deferred, important);
        if (deferred) {
            declarations.putDeferred("text_wrap_mode", index, .{ .wrap_from_white_space = value }, important);
        } else if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset")) {
            declarations.putInherit("text_wrap_mode", index, important);
        } else if (std.ascii.eqlIgnoreCase(value, "initial")) {
            declarations.put("text_wrap_mode", index, .wrap, important);
        } else {
            declarations.put("text_wrap_mode", index, TextWrapMode.ofWhiteSpace(try parseLonghand("white_space", value)), important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "text-wrap")) {
        if (deferred) return error.UnsupportedValue;
        const wrap_index = comptime fieldIndex("text_wrap_mode");
        const style_index = comptime fieldIndex("text_wrap_style");
        if (inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset")) {
            try putLonghand(declarations, "text_wrap_mode", wrap_index, value, false, important);
            try putLonghand(declarations, "text_wrap_style", style_index, value, false, important);
            return true;
        }
        var tokens: @import("visual_values.zig").Tokens = .{ .raw = value };
        var mode: ?TextWrapMode = null;
        var style: ?TextWrapStyle = null;
        while (try tokens.next()) |current| {
            if (parseLonghand("text_wrap_mode", current)) |parsed| {
                if (mode != null) return error.UnsupportedValue;
                mode = parsed;
            } else |_| {
                if (style != null) return error.UnsupportedValue;
                style = try parseLonghand("text_wrap_style", current);
            }
        }
        if (mode == null and style == null) return error.UnsupportedValue;
        declarations.put("text_wrap_mode", wrap_index, mode orelse .wrap, important);
        declarations.put("text_wrap_style", style_index, style orelse .auto, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "list-style-type")) {
        try putLonghand(declarations, "list_style", comptime fieldIndex("list_style"), value, deferred, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "list-style")) {
        const type_slot = comptime fieldIndex("list_style");
        const position_slot = comptime fieldIndex("list_style_position");
        if (deferred) {
            declarations.putDeferred("list_style", type_slot, .{ .list_shorthand = value }, important);
            declarations.putDeferred("list_style_position", position_slot, .{ .list_shorthand = value }, important);
        } else if (inherits or std.ascii.eqlIgnoreCase(value, "unset") or std.ascii.eqlIgnoreCase(value, "initial")) {
            try putLonghand(declarations, "list_style", type_slot, value, false, important);
            try putLonghand(declarations, "list_style_position", position_slot, value, false, important);
        } else {
            const parts = try parseBoundedListStyle(value);
            declarations.put("list_style", type_slot, parts.kind, important);
            declarations.put("list_style_position", position_slot, parts.position, important);
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "inset-inline")) {
        try putLogicalEdgePair(declarations, .{ "inset_inline_start", "inset_inline_end" }, value, deferred, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "inset-block")) {
        try putLogicalEdgePair(declarations, .{ "inset_block_start", "inset_block_end" }, value, deferred, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "inset")) {
        const css_wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        const sizes = if (css_wide) @as([4][]const u8, @splat(value)) else try spacing(value);
        if (deferred) return error.UnsupportedValue;
        inline for (.{ "top", "right", "bottom", "left" }, 0..) |edge, i|
            try putLonghand(declarations, edge, comptime fieldIndex(edge), sizes[i], false, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "place-items")) {
        if (deferred) return error.UnsupportedValue;
        const wide = inherits or std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset");
        var items = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
        const block = items.next() orelse return error.UnsupportedValue;
        const inline_value = items.next() orelse block;
        if (items.next() != null) return error.UnsupportedValue;
        if (!wide) {
            _ = try parseLonghand("align_items", block);
            _ = try parseLonghand("justify_items", inline_value);
        }
        try putLonghand(declarations, "align_items", comptime fieldIndex("align_items"), block, false, important);
        try putLonghand(declarations, "justify_items", comptime fieldIndex("justify_items"), inline_value, false, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "justify-items") and deferred) return error.UnsupportedValue;
    if (std.ascii.eqlIgnoreCase(name, "padding-inline")) {
        try putLogicalEdgePair(declarations, .{ "padding_inline_start", "padding_inline_end" }, value, deferred, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "padding-block")) {
        try putLogicalEdgePair(declarations, .{ "padding_block_start", "padding_block_end" }, value, deferred, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "margin-inline")) {
        try putLogicalEdgePair(declarations, .{ "margin_inline_start", "margin_inline_end" }, value, deferred, important);
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "margin-block")) {
        try putLogicalEdgePair(declarations, .{ "margin_block_start", "margin_block_end" }, value, deferred, important);
        return true;
    }
    const is_padding = std.ascii.eqlIgnoreCase(name, "padding");
    const is_margin = std.ascii.eqlIgnoreCase(name, "margin");
    if (is_padding or is_margin) {
        if (deferred) {
            if (is_padding) {
                inline for (.{ "padding_top", "padding_right", "padding_bottom", "padding_left" }) |field|
                    declarations.putDeferred(field, comptime fieldIndex(field), .{ .padding_shorthand = value }, important);
            } else {
                if (!standard_adjust) return error.UnsupportedValue;
                inline for (.{ "margin_top", "margin_right", "margin_bottom", "margin_left" }) |field|
                    declarations.putDeferred(field, comptime fieldIndex(field), .{ .margin_shorthand = value }, important);
            }
            return true;
        }
        const sizes = if (inherits) @as([4][]const u8, @splat(value)) else try spacing(value);
        inline for (style_fields, 0..) |field, index| {
            const edges = .{ "top", "right", "bottom", "left" };
            inline for (edges, 0..) |edge, side| {
                if (comptime std.mem.eql(u8, field, "padding_" ++ edge)) {
                    if (is_padding) {
                        try putLonghand(declarations, field, index, sizes[side], false, important);
                    }
                } else if (comptime std.mem.eql(u8, field, "margin_" ++ edge)) {
                    if (is_margin) {
                        try putLonghand(declarations, field, index, sizes[side], false, important);
                    }
                }
            }
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "mix-blend-mode") and !checked_capture_values)
        return error.UnsupportedProperty;
    if (std.ascii.eqlIgnoreCase(name, "contain-intrinsic-size")) {
        if (!checked_capture_values or deferred) return error.UnsupportedProperty;
        try putIntrinsicSize(declarations, value, important);
        return true;
    }
    if (checked_capture_values and provablyInvalidCaptureDeclaration(name, value))
        return true;
    if (std.ascii.eqlIgnoreCase(name, "display") and std.ascii.eqlIgnoreCase(value, "contents")) {
        if (!policy.allowsLiteralBoxless()) return error.UnsupportedValue;
        declarations.put("display", comptime fieldIndex("display"), .contents, important);
        return true;
    }
    return false;
}

noinline fn parseOrdinaryLonghand(declarations: *Declarations, name: []const u8, value: []const u8, deferred: bool, important: bool) ParseError!void {
    @setEvalBranchQuota(24000);
    var matched = false;
    inline for (style_fields, 0..) |field, index| {
        const css_name = comptime cssName(field);
        if (comptime std.mem.eql(u8, field, "svg_shape_hint") or std.mem.eql(u8, field, "svg_mask_type") or std.mem.eql(u8, field, "svg_mask_mode") or std.mem.eql(u8, field, "neutral_filter") or std.mem.startsWith(u8, field, "font_synthesis_")) continue;
        if (std.ascii.eqlIgnoreCase(name, css_name)) {
            try putLonghand(declarations, field, index, value, deferred, important);
            matched = true;
        }
    }
    if (!matched) return error.UnsupportedProperty;
}

noinline fn parseDeclarationsIntoFor(declarations: *Declarations, body: []const u8, custom_storage: ?[]vars.Input, containers: bool, ordinary_limit: usize, standard_adjust: bool, first_frame_transitions: bool, policy: DeclarationPolicy, retain_qualified_lab: bool, value_authority: CaptureValueAuthority) ParseError!void {
    // Compile-time work for the fixed property table; runtime declaration caps are unchanged.
    @setEvalBranchQuota(24000);
    declarations.* = .{};
    var entries: DeclarationEntries = .{ .rest = body };
    var ordinary_or_legacy_count: usize = 0;
    var custom_count: usize = 0;
    var identity_count: usize = 0;
    while (try entries.next()) |raw| {
        if (declarations.source_declaration == std.math.maxInt(u16)) return error.DeclarationLimit;
        declarations.source_declaration += 1;
        const entry = DeclarationEntry.split(raw) catch |err| {
            // Preserve the previous error precedence for ordinary legacy input.
            if (custom_storage == null and ordinary_or_legacy_count == max_declarations) return error.DeclarationLimit;
            return err;
        };
        // Chromium does not recognize this prefixed spelling. Its body
        // is balanced by the declaration lexer, but it must never become
        // an alias or outrank the standard property.
        if (chromiumUnrecognizedTextDecoration(entry.name)) continue;
        if (staticIdentity(entry.name, standard_adjust)) |identity| {
            if (identity_count == max_static_identity_declarations) return error.DeclarationLimit;
            try checkStaticIdentity(identity, entry.value);
            identity_count += 1;
            continue;
        }
        if (custom_storage == null and ordinary_or_legacy_count == max_declarations) return error.DeclarationLimit;
        const custom = entry.isCustom();
        if (custom_storage) |storage| {
            if (custom) {
                if (custom_count == storage.len) return error.DeclarationLimit;
                custom_count += 1;
            } else {
                if (ordinary_or_legacy_count == ordinary_limit) return error.DeclarationLimit;
                ordinary_or_legacy_count += 1;
            }
        } else {
            ordinary_or_legacy_count += 1;
        }
        // In the admitted horizontal render profile these declarations
        // share the exact physical field and source sequence, with original
        // importance/layer/var semantics. CSSOM's property names are not
        // rewritten. Compact and inline paths share this same boundary.
        const name = if (custom) entry.name else HorizontalLogicalSizing.physicalProperty(canonicalProperty(entry.name));
        if (!policy.passiveOverflowClip() and std.ascii.eqlIgnoreCase(name, "overflow-clip-margin"))
            return error.UnsupportedProperty;
        if (!custom and FontShorthand.exactWord(name, "font all font-style font-synthesis font-synthesis-style"))
            declarations.author_font_reset = true;
        var value = entry.value;
        var important = false;
        const contains_var = std.ascii.findIgnoreCase(value, "var(") != null;
        const bang_at: ?usize = if (FontShorthand.exactWord(name, "font font-family")) blk: {
            const offset = FontFamily.declarationDelimiter(value, '!') catch |err| return fontBoundaryError(err);
            break :blk if (offset == value.len) null else offset;
        } else try vars.importantAt(value);
        if (bang_at) |bang| {
            const priority = value[bang + 1 ..];
            const is_font_family = FontShorthand.exactWord(name, "font font-family");
            if (!(if (is_font_family) FontFamily.isImportant(priority) else std.ascii.eqlIgnoreCase(trim(priority), "important"))) {
                // A structurally delimited variable declaration with a broken
                // priority suffix cannot participate in the cascade.
                if (contains_var or is_font_family) continue;
                return error.UnsupportedValue;
            }
            value = trim(value[0..bang]);
            important = true;
        }
        if (custom) {
            if (!vars.isName(name) or std.ascii.eqlIgnoreCase(value, "revert") or std.ascii.eqlIgnoreCase(value, "revert-layer")) return error.UnsupportedValue;
            if (value.len > vars.max_tokens) return error.VariableLimit;
            if (contains_var) _ = @import("conditional_value.zig").inspect(value) catch continue;
            const slot = if (custom_storage) |storage| &storage[declarations.custom_count] else &declarations.declarations[declarations.custom_count];
            slot.* = .{ .name = name, .raw = value, .priority = if (important) important_bit else 0 };
            declarations.custom_count += 1;
            continue;
        }
        if (value.len == 0) return error.InvalidSyntax;
        if (contains_var and value.len > vars.max_tokens) return error.VariableLimit;
        const deferred = if (contains_var) (@import("conditional_value.zig").inspect(value) catch continue).has_var else false;
        if (retain_qualified_lab and !deferred and std.ascii.eqlIgnoreCase(name, "color") and absoluteLabToken(value)) {
            switch (ColorCSSOM.specified(value)) {
                // Preserve this exact declaration's existing priority and
                // source-order winner slot; do not rescan losing values.
                .valid => declarations.putDeferred("color", comptime fieldIndex("color"), .{ .paint_color = value }, important),
                .invalid => {},
                .unsupported => return error.UnsupportedValue,
            }
            continue;
        }
        if (try parseScopedSynthesis(declarations, name, value, important, contains_var, policy)) continue;
        if (policy == .neutral_grayscale_probe and std.ascii.eqlIgnoreCase(name, "filter")) {
            const field = "neutral_filter";
            const slot = comptime fieldIndex(field);
            if (std.ascii.eqlIgnoreCase(value, "inherit"))
                declarations.putInherit(field, slot, important)
            else if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
                declarations.put(field, slot, NativeGray.Effect.none, important)
            else if (deferred)
                declarations.putDeferred(field, slot, .{ .variable = value }, important)
            else
                declarations.put(field, slot, NativeGray.Effect.resolved(value) catch return error.UnsupportedValue, important);
            continue;
        }
        if (policy == .neutral_grayscale_probe and std.ascii.eqlIgnoreCase(name, "all")) return error.UnsupportedValue;
        // Canonical single-keyword list-item = block flow + marker.
        // Keep it distinct through cascade so later display (such as flex)
        // can override it, and the flow consumer must prove marker policy.
        if (std.ascii.eqlIgnoreCase(name, "display") and std.ascii.eqlIgnoreCase(value, "list-item")) {
            if (!policy.hasOrdinaryListDisplay()) return error.UnsupportedValue;
            declarations.put("display", comptime fieldIndex("display"), Display.list_item, important);
            continue;
        }
        if (std.ascii.eqlIgnoreCase(name, "shape-rendering")) {
            if (!policy.hasShapeRendering() or contains_var) return error.UnsupportedProperty;
            const hint = "svg_shape_hint";
            const slot = comptime fieldIndex(hint);
            if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
                declarations.putInherit(hint, slot, important)
            else if (std.ascii.eqlIgnoreCase(value, "initial"))
                declarations.put(hint, slot, SvgShapeRendering.auto, important)
            else
                declarations.put(hint, slot, SvgShapeRendering.parse(value) catch return error.UnsupportedValue, important);
            continue;
        }
        if (std.ascii.eqlIgnoreCase(name, "mask-type")) {
            if (policy != .integral_svg_mask) return error.UnsupportedProperty;
            if (contains_var or std.ascii.eqlIgnoreCase(value, "revert") or std.ascii.eqlIgnoreCase(value, "revert-layer")) return error.UnsupportedValue;
            const field = "svg_mask_type";
            const slot = comptime fieldIndex(field);
            if (std.ascii.eqlIgnoreCase(value, "inherit"))
                declarations.putInherit(field, slot, important)
            else if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
                declarations.put(field, slot, SvgMaskType.luminance, important)
            else
                declarations.put(field, slot, try parseLonghand(field, value), important);
            continue;
        }
        if (std.ascii.eqlIgnoreCase(name, "mask-mode")) {
            if (policy != .integral_svg_mask) return error.UnsupportedProperty;
            if (contains_var or std.ascii.eqlIgnoreCase(value, "revert") or std.ascii.eqlIgnoreCase(value, "revert-layer")) return error.UnsupportedValue;
            const field = "svg_mask_mode";
            const slot = comptime fieldIndex(field);
            if (std.ascii.eqlIgnoreCase(value, "inherit"))
                declarations.putInherit(field, slot, important)
            else if (std.ascii.eqlIgnoreCase(value, "initial") or std.ascii.eqlIgnoreCase(value, "unset"))
                declarations.put(field, slot, SvgMaskMode.match_source, important)
            else
                declarations.put(field, slot, try parseLonghand(field, value), important);
            continue;
        }
        // The compact standalone scope does not certify CSS-wide rollback
        // or all across otherwise unimplemented SVG properties.
        if (policy == .integral_svg_mask and std.ascii.eqlIgnoreCase(name, "all")) return error.UnsupportedValue;
        const scrollbar_width = std.ascii.eqlIgnoreCase(name, "scrollbar-width");
        const scrollbar = scrollbar_width or std.ascii.eqlIgnoreCase(name, "scrollbar-gutter") or
            std.ascii.eqlIgnoreCase(name, "scrollbar-color");
        const author_scale = std.ascii.eqlIgnoreCase(name, "scale");
        const author_touch = std.ascii.eqlIgnoreCase(name, "touch-action");
        // Literal manipulation only. A separate late proof is mandatory
        // even when a retained declaration happens to lose the cascade.
        if (scrollbar and policy != .capture_passive_block_fit) {
            if (!value_authority.independent_scrollbar_none or !scrollbar_width or contains_var or
                !std.ascii.eqlIgnoreCase(value, "none"))
                return error.UnsupportedProperty;
            // Do not enable the legacy coupled intrinsic/controls profile.
            // The ordinary final frame must separately prove the used owner.
            declarations.has_independent_scrollbar_none = true;
            declarations.put("scrollbar_width", comptime fieldIndex("scrollbar_width"), Scrollbar.Width.none, important);
            continue;
        }
        if (author_touch and policy != .capture_passive_block_fit and
            (!value_authority.independent_dormant_touch or contains_var or !std.ascii.eqlIgnoreCase(value, "manipulation")))
            return error.UnsupportedProperty;
        if (author_scale and !value_authority.independent_scale and policy != .capture_passive_block_fit)
            return error.UnsupportedProperty;
        if (scrollbar) declarations.has_scrollbar_appearance = true;
        if (author_touch) declarations.has_touch_action = true;
        if (author_scale) declarations.has_author_scale = true;
        if ((policy == .capture_passive_block_fit or policy.independentFitHeight()) and !contains_var and std.ascii.eqlIgnoreCase(name, "height") and
            std.ascii.eqlIgnoreCase(value, "fit-content"))
        {
            declarations.put("height", comptime fieldIndex("height"), @as(Height, .fit_content), important);
            continue;
        }
        if (policy.initialSizeContainment() and std.ascii.eqlIgnoreCase(name, "contain-intrinsic-size")) {
            // Ordinary recovered static sheets only. The archive policy
            // still owns remembered, none and CSS-wide representations here.
            if (deferred) return error.UnsupportedProperty;
            var tokens = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
            const inline_px = try pixels(tokens.next() orelse return error.UnsupportedValue, true);
            const block_px = if (tokens.next()) |token| try pixels(token, true) else inline_px;
            if (tokens.next() != null) return error.UnsupportedValue;
            const a = "contain_intrinsic_width";
            const b = "contain_intrinsic_height";
            declarations.put(a, comptime fieldIndex(a), @as(IntrinsicHeight, .{ .fallback_px = inline_px }), important);
            declarations.put(b, comptime fieldIndex(b), @as(IntrinsicHeight, .{ .fallback_px = block_px }), important);
            continue;
        }
        if (try parseOrdinaryFront(declarations, name, value, deferred, important, containers, standard_adjust, first_frame_transitions, policy.checkedCapture())) continue;
        if (try parseOrdinaryLayout(declarations, name, value, deferred, important)) continue;
        if (try parseOrdinaryVisual(declarations, name, value, deferred, important, standard_adjust, policy)) continue;
        try parseOrdinaryLonghand(declarations, name, value, deferred, important);
    }
    if (custom_storage) |storage| declarations.compact_custom = storage[0..declarations.custom_count];
}

fn parseCompactDeclarations(body: []const u8, arena: std.mem.Allocator) (ParseError || error{OutOfMemory})!Declarations {
    return parseCompactDeclarationsFor(body, arena, false, max_compact_ordinary_declarations, false, false, .legacy, .{});
}

fn parseCompactDeclarationsFor(body: []const u8, arena: std.mem.Allocator, containers: bool, ordinary_limit: usize, standard_adjust: bool, first_frame_transitions: bool, policy: DeclarationPolicy, value_authority: CaptureValueAuthority) (ParseError || error{OutOfMemory})!Declarations {
    var entries: DeclarationEntries = .{ .rest = body };
    var custom_count: usize = 0;
    var ordinary_count: usize = 0;
    var identity_count: usize = 0;
    while (try entries.next()) |raw| {
        const entry = try DeclarationEntry.split(raw);
        if (staticIdentity(entry.name, standard_adjust) != null) {
            if (identity_count == max_static_identity_declarations) return error.DeclarationLimit;
            identity_count += 1;
        } else if (entry.isCustom()) {
            if (custom_count == max_compact_custom_declarations) return error.DeclarationLimit;
            custom_count += 1;
        } else {
            if (ordinary_count == ordinary_limit) return error.DeclarationLimit;
            ordinary_count += 1;
        }
    }
    const storage = try arena.alloc(vars.Input, custom_count);
    errdefer arena.free(storage);
    return parseDeclarationsWithValueAuthority(body, storage, containers, ordinary_limit, standard_adjust, first_frame_transitions, policy, value_authority);
}

fn betweenRules(source: []const u8) ParseError![]const u8 {
    var remaining = trim(source);
    while (std.mem.startsWith(u8, remaining, "/*")) {
        const end = std.mem.indexOfPos(u8, remaining, 2, "*/") orelse return error.InvalidSyntax;
        remaining = trim(remaining[end + 2 ..]);
    }
    return remaining;
}

/// The complete qualified-rule envelope was already validated by the
/// caller. This is only an invalidity proof, never support for an unknown
/// valid selector. A single malformed branch invalidates the entire list.
pub const SelectorParseProfile = enum { portable, chromium_158_linux_headless_stock };

pub fn definitelyMalformedSelectorList(source: []const u8) bool {
    return definitelyMalformedSelectorListFor(source, .portable);
}

pub fn definitelyMalformedSelectorListFor(source: []const u8, profile: SelectorParseProfile) bool {
    if (std.mem.indexOfScalar(u8, source, '\\') != null or
        std.mem.indexOfScalar(u8, source, 0) != null or !std.unicode.utf8ValidateSlice(source)) return false;
    var depth: usize = 0;
    var quote: ?u8 = null;
    var start: usize = 0;
    var i: usize = 0;
    while (i < source.len) : (i += 1) {
        const ch = source[i];
        if (quote) |q| {
            if (ch == q) quote = null;
            continue;
        }
        if (std.mem.startsWith(u8, source[i..], "/*")) {
            const end = std.mem.indexOfPos(u8, source, i + 2, "*/") orelse return false;
            i = end + 1;
            continue;
        }
        switch (ch) {
            '\'', '"' => quote = ch,
            '.' => if (depth == 0) {
                var name = i + 1;
                skipSelectorComments(source, &name) catch return false;
                if (invalidClassStart(source, name)) return true;
            },
            ':' => if (depth == 0 and (malformedLegacyPseudo(source, i) or
                (profile == .chromium_158_linux_headless_stock and chromiumInvalidAuthorPseudo(source, i)))) return true,
            '[' => {
                if (depth == 0 and attributeMissingOperand(source, i + 1)) return true;
                depth += 1;
            },
            '(', '{' => depth += 1,
            ']', ')', '}' => {
                if (depth == 0) return false;
                depth -= 1;
            },
            ',' => if (depth == 0) {
                if (malformedSelectorBranch(source[start..i])) return true;
                start = i + 1;
            },
            else => {},
        }
    }
    return depth == 0 and quote == null and malformedSelectorBranch(source[start..]);
}

// Exact vendor tokens unrecognized by pinned Chromium author syntax.
// Only used by the outer selector-list scanner, never inside attribute
// selectors or nested forgiving selector lists.
fn chromiumInvalidAuthorPseudo(source: []const u8, first_colon: usize) bool {
    var at = first_colon + 1;
    skipSelectorComments(source, &at) catch return false;
    const double = at < source.len and source[at] == ':';
    if (double) {
        at += 1;
        skipSelectorComments(source, &at) catch return false;
    }
    const name = ident(source, &at) catch return false;
    if (at < source.len and (source[at] >= 0x80 or source[at] == '(')) return false;
    if (!double) return std.ascii.eqlIgnoreCase(name, "-moz-focusring") or std.ascii.eqlIgnoreCase(name, "-moz-ui-invalid") or std.ascii.eqlIgnoreCase(name, "-ms-input-placeholder");
    for ([_][]const u8{ "-moz-focus-inner", "-moz-focus-outer", "-moz-color-swatch", "-moz-range-thumb", "-moz-range-track", "-moz-placeholder", "-ms-thumb", "-ms-expand" }) |known|
        if (std.ascii.eqlIgnoreCase(name, known)) return true;
    return false;
}

fn malformedSelectorBranch(raw: []const u8) bool {
    const branch = betweenRules(raw) catch return false;
    if (branch.len == 0) return true;
    if (branch[0] == '.' or branch[0] == '#') {
        var i: usize = 1;
        // '#' and its name must be one ID hash token. A leading dot
        // is a delimiter; a comment can precede the ident token.
        if (branch[0] == '.') skipSelectorComments(branch, &i) catch return false;
        return invalidClassStart(branch, i);
    }
    if (branch[0] == '[') {
        var i: usize = 1;
        skipSpace(branch, &i);
        if (i < branch.len and std.ascii.isDigit(branch[i])) return true;
        if (i + 1 < branch.len and branch[i] == '-' and std.ascii.isDigit(branch[i + 1])) return true;
        if (i < branch.len and branch[i] == '|') {
            i += 1;
            if (i < branch.len and space(branch[i])) return true;
        }
    }
    return false;
}

fn invalidClassStart(input: []const u8, at: usize) bool {
    // An unrecognized non-ASCII prefix can be an interop gap;
    // never turn this diagnostic into permission to drop its rule.
    if (at < input.len and (input[at] >= 0x80 or (input[at] == '-' and at + 1 < input.len and input[at + 1] >= 0x80))) return false;
    return !identStarts(input, at);
}

fn attributeMissingOperand(source: []const u8, start: usize) bool {
    var i = start;
    skipSelectorTrivia(source, &i) catch return false;
    _ = ident(source, &i) catch return false;
    skipSelectorTrivia(source, &i) catch return false;
    if (i == source.len) return false;
    if (std.mem.indexOfScalar(u8, "~|^$*", source[i]) != null) i += 1;
    if (i == source.len or source[i] != '=') return false;
    i += 1;
    skipSelectorTrivia(source, &i) catch return false;
    return i < source.len and source[i] == ']';
}

fn malformedLegacyPseudo(source: []const u8, colon: usize) bool {
    var at = colon + 1;
    if (at == source.len) return false;
    const double = source[at] == ':';
    if (double) at += 1;
    const name = ident(source, &at) catch return false;
    if (std.ascii.eqlIgnoreCase(name, "first-line")) {
        // CSS Pseudo defines no selector combinator rooted in a
        // first-line box, nor an attribute selector on its box.
        skipSelectorTrivia(source, &at) catch return false;
        return at < source.len and std.mem.indexOfScalar(u8, ">+~[", source[at]) != null;
    }
    if (double or at >= source.len or source[at] != '(') return false;
    const dir = std.ascii.eqlIgnoreCase(name, "dir");
    const lang = std.ascii.eqlIgnoreCase(name, "lang");
    if (!dir and !lang) return false;
    const end = std.mem.indexOfScalarPos(u8, source, at + 1, ')') orelse return false;
    const args = trim(source[at + 1 .. end]);
    if (args.len == 0) return true;
    if (dir) {
        // ASCII arguments only. Nested syntax, comments, or escapes
        // remain outside this proof (not treated as invalid).
        for (args) |ch| if (!(std.ascii.isAlphabetic(ch) or space(ch) or ch == ',')) return false;
        return !(std.ascii.eqlIgnoreCase(args, "ltr") or std.ascii.eqlIgnoreCase(args, "rtl"));
    }
    // Every item in a language list is a string or ident. This narrow
    // check recognizes an unquoted decimal item only.
    var items = std.mem.splitScalar(u8, args, ',');
    while (items.next()) |item| {
        const clean = trim(item);
        if (clean.len == 0) return false;
        for (clean) |ch| if (!(std.ascii.isAlphabetic(ch) or std.ascii.isDigit(ch) or ch == '-')) return false;
    }
    items.reset();
    while (items.next()) |item| {
        const clean = trim(item);
        if (std.ascii.isDigit(clean[0])) return true;
    }
    return false;
}

pub fn parse(source: []const u8) ParseError!Program {
    var scratch: Program = undefined;
    try parseInto(source, .inline_only, &scratch);
    return scratch;
}

pub const SourceProfile = enum {
    inline_only,
    initial_size_containment,
    /// Literal boxless display on a typed DIV subject, not capture authority.
    recovered_size_and_boxless,
    recovered_passive_clip,
    recovered_size_and_clip,
    integral_svg_mask,
    neutral_grayscale_probe,
    linked,
    container_inline,
    container_certified_linked,
    container_certified_linked_no_file_owner,
    container_certified_linked_synthesis,
    container_certified_linked_synthesis_no_file_owner,
    container_certified_linked_highlights,
    container_certified_linked_shape_modes,
    container_certified_linked_shape_modes_no_file_owner,
    container_certified_linked_list_display,
    container_certified_linked_file_list_display,
    container_certified_linked_shape_list_display,
    container_certified_linked_shape_file_list_display,
    container_certified_linked_list_display_fit,
    container_certified_linked_file_list_display_fit,
    container_certified_linked_shape_list_display_fit,
    container_certified_linked_shape_file_list_display_fit,
    container_certified_linked_vectors,
    container_certified_linked_file_pseudo,
    container_certified_linked_input_parts,
    container_certified_linked_passive_block_fit,
    certified_linked,
    history_free_certified_linked,
    archive_certified_linked,
    archive_history_free_certified_linked,
    archive_initial_certified_linked,
    archive_initial_history_free_certified_linked,

    /// Only properties with independently established eligibility are
    /// retained. This never carries resource, selector-state or widget authority.
    pub fn forRecoveredProperties(eligible: struct { size_containment: bool, passive_clip: bool, passive_boxless: bool = false }) ?SourceProfile {
        // Leave the already-owned passive clip pair untouched, even for
        // inconsistent facts. Boxless is an independent ordinary text
        // owner, never a new combined clip/contents rendering pathway.
        if (eligible.passive_clip)
            return if (eligible.size_containment) .recovered_size_and_clip else .recovered_passive_clip;
        if (!eligible.size_containment) return null;
        return if (eligible.passive_boxless) .recovered_size_and_boxless else .initial_size_containment;
    }

    pub fn retainsRecoveredPassiveClip(profile: SourceProfile) bool {
        return profile == .recovered_passive_clip or profile == .recovered_size_and_clip;
    }

    pub fn certifiedLinked(profile: SourceProfile) bool {
        return profile == .certified_linked or profile == .history_free_certified_linked or profile.archiveEscapes();
    }
    fn historyFree(profile: SourceProfile) bool {
        return profile == .history_free_certified_linked or profile == .archive_history_free_certified_linked or profile == .archive_initial_history_free_certified_linked;
    }
    pub fn linkedContainers(profile: SourceProfile) bool {
        return profile == .container_certified_linked or profile == .container_certified_linked_no_file_owner or
            profile.independentListDisplay() or profile.linkedFontSynthesis();
    }

    pub fn linkedFontSynthesis(profile: SourceProfile) bool {
        return profile == .container_certified_linked_synthesis or profile == .container_certified_linked_synthesis_no_file_owner or profile.retainsSelection();
    }

    fn retainsSelection(profile: SourceProfile) bool {
        return profile.independentPassiveHighlights() or profile.vectorHints();
    }
    pub fn independentPassiveHighlights(profile: SourceProfile) bool {
        return profile == .container_certified_linked_highlights or profile.independentShapeRendering();
    }

    pub fn independentShapeRendering(profile: SourceProfile) bool {
        return profile == .container_certified_linked_shape_modes or profile == .container_certified_linked_shape_modes_no_file_owner or
            profile == .container_certified_linked_shape_list_display or profile == .container_certified_linked_shape_file_list_display or
            profile == .container_certified_linked_shape_list_display_fit or profile == .container_certified_linked_shape_file_list_display_fit;
    }

    pub fn independentNoFileOwner(profile: SourceProfile) bool {
        return switch (profile) {
            .container_certified_linked_no_file_owner,
            .container_certified_linked_synthesis_no_file_owner,
            .container_certified_linked_shape_modes_no_file_owner,
            .container_certified_linked_file_list_display,
            .container_certified_linked_shape_file_list_display,
            .container_certified_linked_file_list_display_fit,
            .container_certified_linked_shape_file_list_display_fit,
            => true,
            else => false,
        };
    }

    /// Retain ordinary authored display as a separate principal-flow fact.
    /// No DOM disclosure, native input or generated marker right follows.
    pub fn withIndependentListDisplay(profile: SourceProfile) SourceProfile {
        return switch (profile) {
            .container_certified_linked => .container_certified_linked_list_display,
            .container_certified_linked_no_file_owner => .container_certified_linked_file_list_display,
            .container_certified_linked_shape_modes => .container_certified_linked_shape_list_display,
            .container_certified_linked_shape_modes_no_file_owner => .container_certified_linked_shape_file_list_display,
            else => profile,
        };
    }

    pub fn independentListDisplay(profile: SourceProfile) bool {
        return switch (profile) {
            .container_certified_linked_list_display,
            .container_certified_linked_file_list_display,
            .container_certified_linked_shape_list_display,
            .container_certified_linked_shape_file_list_display,
            .container_certified_linked_file_list_display_fit,
            .container_certified_linked_shape_file_list_display_fit,
            .container_certified_linked_list_display_fit,
            .container_certified_linked_shape_list_display_fit,
            => true,
            else => false,
        };
    }

    /// Independent value scope; all underlying selector and generated
    /// target authority remains exactly that of the original profile.
    pub fn withIndependentFitHeight(profile: SourceProfile) SourceProfile {
        return switch (profile) {
            .container_certified_linked_list_display => .container_certified_linked_list_display_fit,
            .container_certified_linked_file_list_display => .container_certified_linked_file_list_display_fit,
            .container_certified_linked_shape_list_display => .container_certified_linked_shape_list_display_fit,
            .container_certified_linked_shape_file_list_display => .container_certified_linked_shape_file_list_display_fit,
            else => profile,
        };
    }

    fn independentFitHeight(profile: SourceProfile) bool {
        return switch (profile) {
            .container_certified_linked_list_display_fit,
            .container_certified_linked_file_list_display_fit,
            .container_certified_linked_shape_list_display_fit,
            .container_certified_linked_shape_file_list_display_fit,
            => true,
            else => false,
        };
    }

    fn admitsFileButton(profile: SourceProfile) bool {
        return profile.independentNoFileOwner() or profile.retainsFileButton();
    }
    pub fn vectorHints(profile: SourceProfile) bool {
        return profile == .container_certified_linked_vectors or profile.retainsFileButton();
    }
    fn retainsFileButton(profile: SourceProfile) bool {
        return profile == .container_certified_linked_file_pseudo or profile.nativeInputParts();
    }
    pub fn nativeInputParts(profile: SourceProfile) bool {
        return profile == .container_certified_linked_input_parts or profile == .container_certified_linked_passive_block_fit;
    }
    pub fn archiveEscapes(profile: SourceProfile) bool {
        return profile.linkedContainers() or profile == .archive_certified_linked or profile == .archive_history_free_certified_linked or profile.isTimelineFreeArchive();
    }
    fn isTimelineFreeArchive(profile: SourceProfile) bool {
        return profile == .archive_initial_certified_linked or profile == .archive_initial_history_free_certified_linked;
    }
};

fn independentDeclarationPolicy(profile: SourceProfile) DeclarationPolicy {
    if (profile.independentFitHeight()) return if (profile.independentShapeRendering()) .capture_fit_shape_list_display else .capture_fit_list_display;
    return if (profile.independentListDisplay())
        (if (profile.independentShapeRendering()) .capture_shape_list_display else .capture_list_display)
    else
        .capture_shape_modes;
}

/// Passed separately so one new widget proof cannot broaden or multiply
/// unrelated declaration, mask, history, or selector-family profiles.
pub const CaptureSelectorAuthority = NativeInputParts.LinkedSelectorAuthority;

/// Independent stylesheet value retention. This never appoints a
/// selector, transformed paint, hit-test or containing-block owner.
pub const CaptureValueAuthority = packed struct {
    independent_scale: bool = false,
    independent_dormant_touch: bool = false,
    independent_scrollbar_none: bool = false,

    pub fn any(self: CaptureValueAuthority) bool {
        return self.independent_scale or self.independent_dormant_touch or self.independent_scrollbar_none;
    }

    pub fn validFor(self: CaptureValueAuthority, profile: SourceProfile) bool {
        return !self.any() or
            (profile.certifiedLinked() and profile.linkedContainers() and !profile.nativeInputParts());
    }
};

/// Build into caller-owned scratch. On failure this scratch must be discarded.
/// Linked input must have been admitted by the caller under a separate
/// transport capability. Rule, selector and value limits are identical.
pub fn parseInto(source: []const u8, profile: SourceProfile, program: *Program) ParseError!void {
    return parseIntoWithSelectorAuthority(source, profile, program, .{});
}

/// The caller binds this authority to the actual immutable connected
/// input inventory. No generation/rendering API accepts an active part.
pub fn parseIntoWithSelectorAuthority(source: []const u8, profile: SourceProfile, program: *Program, authority: CaptureSelectorAuthority) ParseError!void {
    return parseIntoWithCaptureAuthorities(source, profile, program, authority, .{});
}

pub fn parseIntoWithCaptureAuthorities(source: []const u8, profile: SourceProfile, program: *Program, selector_authority: CaptureSelectorAuthority, value_authority: CaptureValueAuthority) ParseError!void {
    parseIntoPolicy(source, profile, program, null, null, null, selector_authority, value_authority) catch |err| switch (err) {
        error.OutOfMemory => unreachable,
        else => |known| return known,
    };
}

/// The arena and source bytes must outlive this compiled Program.
pub fn parseCompactInto(source: []const u8, profile: SourceProfile, program: *Program, arena: std.mem.Allocator) (ParseError || error{OutOfMemory})!void {
    return parseCompactIntoWithSelectorAuthority(source, profile, program, arena, .{});
}

pub fn parseCompactIntoWithSelectorAuthority(source: []const u8, profile: SourceProfile, program: *Program, arena: std.mem.Allocator, authority: CaptureSelectorAuthority) (ParseError || error{OutOfMemory})!void {
    return parseCompactIntoWithCaptureAuthorities(source, profile, program, arena, authority, .{});
}

/// The supported declaration choice is the same for compact and full
/// author rules; selector authority remains an independent argument.
pub fn parseCompactIntoWithCaptureAuthorities(source: []const u8, profile: SourceProfile, program: *Program, arena: std.mem.Allocator, selector_authority: CaptureSelectorAuthority, value_authority: CaptureValueAuthority) (ParseError || error{OutOfMemory})!void {
    return parseIntoPolicy(source, profile, program, arena, null, null, selector_authority, value_authority);
}

/// Mark offsets refer to exact retained rule beginnings in certified bytes.
/// A non-null empty list still distinguishes a source with declared layers.
pub fn parseCompactLayeredInto(source: []const u8, profile: SourceProfile, program: *Program, arena: std.mem.Allocator, marks: []const RuleLayer) (ParseError || error{OutOfMemory})!void {
    return parseIntoPolicy(source, profile, program, arena, marks, null, .{}, .{});
}

/// A caller that has certified exact linked bytes and complete static
/// selector topology can retain a larger aggregate CSS program and a
/// wider top-level selector list. Inner grammars, recursion and match fuel
/// remain guarded; legacy inline and plain linked callers keep their caps.
pub fn parseCertifiedCaptureInto(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer) (ParseError || error{OutOfMemory})!void {
    return parseCertifiedCaptureFor(source, program, arena, marks, .certified_linked);
}

/// Count the already certified compiler source using precisely the same rule
/// boundaries as the real parser. Allocate only this many rule slots for
/// archives; selector/compound storage and their independent caps stay fixed.
fn archiveCaptureRuleCount(source: []const u8) ParseError!usize {
    var rest = try betweenRules(source);
    var n: usize = 0;
    while (rest.len != 0) {
        if (n == max_archive_captured_rules) return error.RuleLimit;
        const boundary = try @import("rule_boundary.zig").find(rest);
        n += 1;
        rest = try betweenRules(rest[boundary.close + 1 ..]);
    }
    return n;
}

pub fn parseCertifiedCaptureFor(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer, profile: SourceProfile) (ParseError || error{OutOfMemory})!void {
    return parseCertifiedCaptureWithSelectorAuthority(source, program, arena, marks, profile, false, .{});
}

/// The caller has a sealed document and CSS transcript, and has certified
/// the exact compiler source. This opt-in grows only measured rule storage;
/// it neither changes the chosen CSS source profile nor selector limits.
pub fn parseMeasuredCertifiedCaptureFor(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer, profile: SourceProfile) (ParseError || error{OutOfMemory})!void {
    return parseCertifiedCaptureWithSelectorAuthority(source, program, arena, marks, profile, true, .{});
}

/// The host must have completed the immutable initial archive certificate on
/// these exact bytes. Reparse with unchanged rule/declaration semantics and
/// require all measured dimensions to agree. A failed scratch is discarded.
pub fn parseExactInitialArchiveCapture(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer, profile: SourceProfile, measured: ExactArchiveCapacity) (ParseError || error{OutOfMemory})!void {
    if (!profile.isTimelineFreeArchive() or source.len > max_linked_source) return error.SourceLimit;
    try measured.validate();
    try parseCaptureWithCapacity(source, program, arena, marks, profile, measured, true, .{}, .{});
    program.sparse_invalid_registration_defaults = true;
}

/// Allocate exactly the already measured linked syntax. The managed
/// one-shot caller owns receipt provenance; this never changes linked
/// selectors/declarations policy or enables archive-only property behavior.
pub fn parseMeasuredQuietLinkedCapture(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer, measured: ExactArchiveCapacity) (ParseError || error{OutOfMemory})!void {
    if (source.len > max_linked_source) return error.SourceLimit;
    try measured.validate();
    try parseCaptureWithCapacity(source, program, arena, marks, .linked, measured, true, .{}, .{});
}

pub fn parseCertifiedCaptureWithSelectorAuthority(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer, profile: SourceProfile, measured: bool, authority: CaptureSelectorAuthority) (ParseError || error{OutOfMemory})!void {
    return parseCertifiedCaptureWithCaptureAuthorities(source, program, arena, marks, profile, measured, authority, .{});
}

pub fn parseCertifiedCaptureWithCaptureAuthorities(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer, profile: SourceProfile, measured: bool, selector_authority: CaptureSelectorAuthority, value_authority: CaptureValueAuthority) (ParseError || error{OutOfMemory})!void {
    if (!profile.certifiedLinked() or source.len > max_linked_source) return error.SourceLimit;
    try parseCaptureWithCapacity(source, program, arena, marks, profile, .{
        .rules = if (measured) try archiveCaptureRuleCount(source) else max_captured_rules,
        .selectors = max_captured_selectors,
        .compounds = max_captured_parts,
    }, false, selector_authority, value_authority);
}

fn parseCaptureWithCapacity(source: []const u8, program: *Program, arena: std.mem.Allocator, marks: ?[]const RuleLayer, profile: SourceProfile, capacity: ExactArchiveCapacity, require_exact: bool, authority: CaptureSelectorAuthority, values: CaptureValueAuthority) (ParseError || error{OutOfMemory})!void {
    const rules = try arena.alloc(Rule, capacity.rules);
    errdefer arena.free(rules);
    const selectors = try arena.alloc(Selector, capacity.selectors);
    errdefer arena.free(selectors);
    const parts = try arena.alloc(Compound, capacity.compounds);
    errdefer arena.free(parts);
    // Reserve all three stores before changing caller scratch. The owner
    // discards scratch on semantic parse failure; no frame is published.
    try parseIntoPolicy(source, profile, program, arena, marks, .{
        .rules = rules,
        .selectors = selectors,
        .parts = parts,
    }, authority, values);
    if (require_exact and (program.count != capacity.rules or program.selectors_count != capacity.selectors or
        program.parts_count != capacity.compounds)) return error.InvalidSyntax;
}

fn parseIntoPolicy(source: []const u8, profile: SourceProfile, program: *Program, compact_arena: ?std.mem.Allocator, marks: ?[]const RuleLayer, captured: ?CapturedStore, authority: CaptureSelectorAuthority, values: CaptureValueAuthority) (ParseError || error{OutOfMemory})!void {
    const byte_limit: usize = if (profile == .linked or profile.certifiedLinked()) max_linked_source else max_source;
    if (source.len > byte_limit) return error.SourceLimit;
    if (authority.any() and (!profile.linkedContainers() or profile.nativeInputParts())) return error.UnsupportedSelector;
    if (!values.validFor(profile)) return error.UnsupportedProperty;
    program.resetToDefaults();
    program.checked_capture_values = profile.certifiedLinked();
    program.declaration_policy = if (profile == .initial_size_containment)
        .initial_size_containment
    else if (profile == .recovered_passive_clip)
        .recovered_passive_clip
    else if (profile == .recovered_size_and_clip)
        .recovered_size_and_clip
    else if (profile == .recovered_size_and_boxless)
        .recovered_size_and_boxless
    else if (profile == .neutral_grayscale_probe) .neutral_grayscale_probe else if (profile == .integral_svg_mask) .integral_svg_mask else if (profile == .container_certified_linked_passive_block_fit) .capture_passive_block_fit else if (profile.vectorHints()) .capture_vectors else if (profile.independentShapeRendering() or profile.independentListDisplay()) independentDeclarationPolicy(profile) else if (profile.linkedFontSynthesis()) .capture_synthesis else if (program.checked_capture_values) .capture else .legacy;
    program.compact_variables = compact_arena != null;
    program.layer_aware = marks != null;
    program.captured = captured;
    var mark_index: usize = 0;
    var rest = try betweenRules(source);
    while (rest.len != 0) {
        if (program.count == program.ruleView().len) return error.RuleLimit;
        const boundary = try @import("rule_boundary.zig").find(rest);
        const open = boundary.open;
        const close = boundary.close;
        const selectors = try parseSelectors(program, trim(rest[0..open]), if (profile.certifiedLinked()) max_certified_capture_selector_list else max_selector_list, profile, authority);
        const body = rest[open + 1 .. close];
        if (profile.retainsSelection()) for (program.selectorView()[selectors.start..selectors.end]) |sel| {
            if (sel.generated != .selection) continue;
            // Preserve the actual selectors and declarations in Program;
            // only this two-color highlight subset has ordinary typed
            // parsing. No declaration is lowered to ordinary box paint.
            var entries: DeclarationEntries = .{ .rest = body };
            while (try entries.next()) |decl| {
                const entry = try DeclarationEntry.split(decl);
                if (!std.ascii.eqlIgnoreCase(entry.name, "color") and !std.ascii.eqlIgnoreCase(entry.name, "background-color"))
                    return error.UnsupportedProperty;
            }
            break;
        };
        const containers = profile == .container_inline or profile.linkedContainers();
        const ordinary_limit: usize = if (profile.certifiedLinked()) max_certified_ordinary_declarations else max_compact_ordinary_declarations;
        const declarations = parseDeclarationsWithValueAuthority(body, null, containers, ordinary_limit, profile.certifiedLinked(), profile.isTimelineFreeArchive(), program.declaration_policy, values) catch |err| switch (err) {
            error.DeclarationLimit => if (compact_arena) |arena| try parseCompactDeclarationsFor(body, arena, containers, ordinary_limit, profile.certifiedLinked(), profile.isTimelineFreeArchive(), program.declaration_policy, values) else return err,
            else => return err,
        };
        if (profile == .recovered_size_and_boxless and declarations.style.display == .contents) {
            for (program.selectorView()[selectors.start..selectors.end]) |selector| {
                const subject = &program.partView()[selector.parts.end - 1];
                if (selector.generated != null or !std.ascii.eqlIgnoreCase(subject.tag orelse "", "div"))
                    return error.UnsupportedSelector;
            }
        }
        if (isFitHeight(declarations.style.height)) {
            if (program.declaration_policy.independentFitHeight()) {
                program.has_independent_fit_height = true;
                // Only a principal formatting box has this no-box proof.
                for (program.selectorView()[selectors.start..selectors.end]) |selector|
                    if (selector.generated != null) return error.UnsupportedUsedIntrinsicBlockSize;
            } else program.has_passive_intrinsic_height = true;
        }
        if (declarations.has_touch_action and values.independent_dormant_touch) {
            // Only true principal targets have a separate no-box proof.
            for (program.selectorView()[selectors.start..selectors.end]) |selector|
                if (selector.generated != null) return error.UnsupportedProperty;
            program.has_independent_dormant_touch = true;
        }
        if (declarations.has_independent_scrollbar_none) {
            // Do not interpret a pseudo or terminal UA part as an ordinary scrollbox.
            for (program.selectorView()[selectors.start..selectors.end]) |selector|
                if (selector.generated != null) return error.UnsupportedProperty;
            program.has_independent_scrollbar_none = true;
        }
        program.has_touch_action = program.has_touch_action or declarations.has_touch_action;
        program.has_author_scale = program.has_author_scale or declarations.has_author_scale;
        program.has_scrollbar_appearance = program.has_scrollbar_appearance or declarations.has_scrollbar_appearance;
        var selected_layer: ?u5 = null;
        if (marks) |layers| {
            for (program.selectorView()[selectors.start..selectors.end]) |sel| {
                if (sel.rank >= specificity_bound) return error.SelectorLimit;
            }
            const offset = source.len - rest.len;
            if (mark_index < layers.len and layers[mark_index].offset <= offset) {
                const mark = layers[mark_index];
                if (mark.offset != offset or mark.rank == 31) return error.InvalidSyntax;
                selected_layer = mark.rank;
                mark_index += 1;
            }
        }
        const rule: Rule = .{ .selectors = selectors, .declarations = declarations, .layer = selected_layer, .source_offset = source.len - rest.len };
        if (program.captured) |store| store.rules[program.count] = rule else program.rules[program.count] = rule;
        program.count += 1;
        rest = try betweenRules(rest[close + 1 ..]);
    }
    if (marks) |layers| if (mark_index != layers.len) return error.InvalidSyntax;
}

test "typed border color inherits explicit RGB from symmetric parent without inventing an edge" {
    const program = try parse("table{border-color:#dee2e6}tbody,tr,td{border-color:inherit;border-style:solid;border-width:0}td{border-bottom-width:1px}strong{border-color:inherit;border-top:2px solid red}");
    const table = try program.computeWithParent(.{ .tag = "table" }, &.{}, null, .{});
    try std.testing.expectEqual(@as(?Borders, null), table.borders);
    const group = try program.computeWithParent(.{ .tag = "tbody" }, &.{}, null, table);
    const row = try program.computeWithParent(.{ .tag = "tr" }, &.{}, null, group);
    const cell = try program.computeWithParent(.{ .tag = "td" }, &.{}, null, row);
    const edge = cell.borders.?.get(.bottom);
    try std.testing.expectEqual(@as(u32, 1), edge.width);
    try std.testing.expectEqual(BorderColor{ .rgb = .{ .r = 222, .g = 226, .b = 230 } }, edge.color);
    try std.testing.expectEqual(@as(u32, 0), cell.borders.?.get(.top).width);
    const authored = try program.computeWithParent(.{ .tag = "strong" }, &.{}, null, table);
    try std.testing.expectEqual(BorderColor{ .rgb = .{ .r = 255, .g = 0, .b = 0 } }, authored.borders.?.get(.top).color);
}

test "higher specificity wins independently per property" {
    const sheet = try parse(
        "#save { display: inline-block; } " ++
            ".primary { color: #B0c034; } " ++
            "BUTTON.primary { display: none; white-space: PRE-WRAP; } " ++
            "button { color: #010203; } ",
    );
    const style = try sheet.compute(.{ .tag = "button", .id = "save", .classes = &.{"primary"} });
    try std.testing.expectEqual(Display.inline_block, style.display.?);
    try std.testing.expectEqual(WhiteSpace.pre_wrap, style.white_space.?);
    try std.testing.expectEqual(Color{ .r = 0xb0, .g = 0xc0, .b = 0x34 }, style.color.?);
}

test "source order breaks equal specificity and text-identities case stays significant" {
    const sheet = try parse(
        "A.primary { display: block; } " ++
            "a.primary { display: inline; display: none; } " ++
            "a.Primary { display: inline-block; } ",
    );
    try std.testing.expectEqual(Display.none, (try sheet.compute(.{ .tag = "A", .classes = &.{"primary"} })).display.?);
    try std.testing.expectEqual(Display.inline_block, (try sheet.compute(.{ .tag = "A", .classes = &.{"Primary"} })).display.?);
    try std.testing.expect((try sheet.compute(.{ .tag = "div" })).display == null);
}

test "compounds require all terms and same id is case sensitive" {
    const sheet = try parse("button.alpha#confirm.beta { display: none; }");
    try std.testing.expect((try sheet.compute(.{ .tag = "BUTTON", .id = "confirm", .classes = &.{"alpha"} })).display == null);
    try std.testing.expect((try sheet.compute(.{ .tag = "BUTTON", .id = "Confirm", .classes = &.{ "alpha", "beta" } })).display == null);
    try std.testing.expectEqual(Display.none, (try sheet.compute(.{ .tag = "BUTTON", .id = "confirm", .classes = &.{ "beta", "alpha" } })).display.?);
}

test "CSS outside this subset is rejected with explicit category errors" {
    const e = std.testing.expectError;
    try e(error.UnsupportedSelector, parse("a:hover {display:none}"));
    try e(error.UnsupportedSelector, parse("a#one#two {display:none}"));
    try e(error.UnsupportedValue, parse("a{line-height:min(1em, 2px)}"));
    try e(error.UnsupportedValue, parse("a{display:contents}"));
    try std.testing.expectEqual(Display.grid, (try (try parse("a{display:grid}")).compute(.{ .tag = "a" })).display.?);
    try e(error.UnsupportedValue, parse("a{color:#12}"));
    try e(error.UnsupportedValue, parse("a{color:##1234}"));
    try e(error.InvalidSyntax, parse("a{display none}"));
    try e(error.InvalidSyntax, parse("a{display:block"));
}

test "invalid replacement never publishes a partial stylesheet" {
    var sheet = try parse("main {display:block; color:#112233}");
    const input: Element = .{ .tag = "main" };
    const before = try sheet.compute(input);
    try std.testing.expectError(error.UnsupportedValue, sheet.replace("main{display:none} main{color:unknown}"));
    try std.testing.expectEqual(before, try sheet.compute(input));
    try sheet.replace("main{white-space:nowrap}");
    try std.testing.expectEqual(Style{ .white_space = .nowrap, .text_wrap_mode = .nowrap }, try sheet.compute(input));
}

fn repeat(comptime text: []const u8, comptime count: usize) [text.len * count]u8 {
    var out: [text.len * count]u8 = undefined;
    for (0..count) |i| @memcpy(out[i * text.len ..][0..text.len], text);
    return out;
}

test "exact bounds succeed and excess stops with named errors" {
    const good = comptime repeat(".a.b.c.d{display:block;}", max_rules);
    const sheet = try parse(&good);
    try std.testing.expectEqual(max_rules, sheet.count);
    try std.testing.expectError(error.RuleLimit, parse(&(good ++ (comptime repeat("a{}", 1)))));
    try std.testing.expectError(error.SourceLimit, parse(&(@as([max_source + 1]u8, @splat(' ')))));
    try std.testing.expectError(error.SelectorLimit, parse(".a.b.c.d.e{display:none}"));
    try std.testing.expectError(error.SelectorLimit, parse(&(@as([max_ident_bytes + 1]u8, @splat('c')) ++ (comptime repeat("{}", 1)))));
    _ = try parse(&((comptime repeat("a{", 1)) ++ (comptime repeat("display:block;", max_declarations)) ++ (comptime repeat("}", 1))));
    try std.testing.expectError(error.DeclarationLimit, parse(&((comptime repeat("a{", 1)) ++ (comptime repeat("display:block;", max_declarations + 1)) ++ (comptime repeat("}", 1)))));
    try std.testing.expectError(error.ElementLimit, sheet.compute(.{ .tag = "a", .classes = &(@as([max_element_classes + 1][]const u8, @splat("a"))) }));
    try std.testing.expectEqual(Style{}, try (try parse(&(@as([max_source]u8, @splat(' '))))).compute(.{ .tag = "main" }));
}

test "deterministic repetition across full rule and class tables" {
    const source = comptime repeat("p.first.second.third.fourth { display: none; color: #123456; white-space:pre; }", max_rules);
    const sheet = try parse(&source);
    var random = std.Random.DefaultPrng.init(37);
    var shuffled: [max_element_classes][]const u8 = @splat("other");
    @memcpy(shuffled[0..4], &[_][]const u8{ "first", "second", "third", "fourth" });
    for (0..499) |_| {
        random.random().shuffle([]const u8, &shuffled);
        const styled = try sheet.compute(.{ .tag = "p", .classes = &shuffled });
        try std.testing.expectEqual(Style{ .display = .none, .color = .{ .r = 0x12, .g = 0x34, .b = 0x56 }, .white_space = .pre, .text_wrap_mode = .nowrap }, styled);
    }
}

test "descendant matching can retain a farther ancestor that has the correct parent" {
    const sheet = try parse(".panel > article button {display:none}");
    const button: Element = .{ .tag = "button" };
    const panel: Element = .{ .tag = "section", .classes = &.{"panel"} };
    const article: Element = .{ .tag = "article" };
    try std.testing.expectEqual(Display.none, (try sheet.computeWithContext(button, &.{ article, .{ .tag = "div" }, article, panel }, null)).display.?);
    try std.testing.expectEqual(null, (try sheet.computeWithContext(button, &.{ article, .{ .tag = "div" }, panel }, null)).display);
}

test "child does not skip a level and selector universal requires no type" {
    const sheet = try parse("main>*{display:block} main button {height:10px}");
    const button: Element = .{ .tag = "button" };
    const main: Element = .{ .tag = "main" };
    try std.testing.expectEqual(Style{ .display = .block, .height = .{ .px = 10 } }, try sheet.computeWithContext(button, &.{main}, null));
    try std.testing.expectEqual(Style{ .height = .{ .px = 10 } }, try sheet.computeWithContext(button, &.{ .{ .tag = "section" }, main }, null));
}

test "selector lists use maximum matching specificity, not the largest unconditionally" {
    const sheet = try parse(".action, #go {color:#112233} button.action {color:#332211}");
    const a: Element = .{ .tag = "button", .classes = &.{"action"} };
    var both = a;
    both.id = "go";
    try std.testing.expectEqual(Color{ .r = 0x33, .g = 0x22, .b = 0x11 }, (try sheet.compute(a)).color.?);
    try std.testing.expectEqual(Color{ .r = 0x11, .g = 0x22, .b = 0x33 }, (try sheet.compute(both)).color.?);
}

test "attribute presence, exact quoted value, and ASCII case flags are independent" {
    const sheet = try parse("[data-role] {display:block} [data-role='Ship,{A}' s] {width:24px} [data-role='ship,{a}' i] {height:48px}");
    const action: Element = .{ .tag = "button", .attributes = &.{.{ .name = "DATA-ROLE", .value = "Ship,{A}" }} };
    try std.testing.expectEqual(Style{ .display = .block, .width = .{ .px = 24 }, .height = .{ .px = 48 } }, try sheet.compute(action));
    try std.testing.expectEqual(Style{ .display = .block, .height = .{ .px = 48 } }, try sheet.compute(.{
        .tag = "a",
        .attributes = &.{.{ .name = "data-role", .value = "SHIP,{A}" }},
    }));
    try std.testing.expectEqual(Style{}, try sheet.compute(.{ .tag = "a" }));
}

test "document state pseudo classes are explicit and contribute class specificity" {
    const sheet = try parse(":root > button:first-child:disabled {display:none} :checked {width:20px} :enabled:last-child {height:30px}");
    const doc: Element = .{ .tag = "html", .root = true };
    try std.testing.expectEqual(Style{ .display = .none }, try sheet.computeWithContext(.{ .tag = "button", .first_child = true, .disabled = true }, &.{doc}, null));
    try std.testing.expectEqual(Style{ .width = .{ .px = 20 }, .height = .{ .px = 30 } }, try sheet.compute(.{ .tag = "button", .checked = true, .last_child = true, .enabled = true }));
    try std.testing.expectEqual(Style{}, try sheet.computeWithContext(.{ .tag = "button", .first_child = true, .enabled = true }, &.{doc}, null));
}

test "important stylesheet declarations override normal inline; important inline wins within same origin" {
    const sheet = try parse("button {color:#112233!important;width:12px} #go {color:#998877;width:44px!important;width:80px}");
    const button: Element = .{ .tag = "button", .id = "go" };
    try std.testing.expectEqual(Style{ .color = .{ .r = 0x11, .g = 0x22, .b = 0x33 }, .width = .{ .px = 44 } }, try sheet.computeWithContext(button, &.{}, "color:#112244; width:20px"));
    try std.testing.expectEqual(Style{ .color = .{ .r = 0x55, .g = 0x22, .b = 0x44 }, .width = .{ .px = 60 } }, try sheet.computeWithContext(button, &.{}, "color:#552244! IMPORTANT; width:60px!important; width:10px"));
}

test "shorthand expansion competes with side declarations and preserves per-side importance" {
    const sheet = try parse("p {padding:1px 2px 3px!important; padding-right:8px; margin:0 4px 5px 6px; box-sizing:border-box}");
    const out = try sheet.computeWithContext(.{ .tag = "p" }, &.{}, "padding-left: 9px!important; margin-bottom: 0");
    try std.testing.expectEqual(Style{
        .padding_top = .{ .px = 1 },
        .padding_right = .{ .px = 2 },
        .padding_bottom = .{ .px = 3 },
        .padding_left = .{ .px = 9 },
        .margin_top = .{ .px = 0 },
        .margin_right = .{ .px = 4 },
        .margin_bottom = .{ .px = 0 },
        .margin_left = .{ .px = 6 },
        .box_sizing = .border_box,
    }, out);
    const shorter = try (try parse("p{margin:2px 6px; padding:7px}")).compute(.{ .tag = "p" });
    try std.testing.expectEqual(Style{ .margin_top = .{ .px = 2 }, .margin_right = .{ .px = 6 }, .margin_bottom = .{ .px = 2 }, .margin_left = .{ .px = 6 }, .padding_top = .{ .px = 7 }, .padding_right = .{ .px = 7 }, .padding_bottom = .{ .px = 7 }, .padding_left = .{ .px = 7 } }, shorter);
}

test "background and border contributions cascade separately from text color" {
    const sheet = try parse("*{background-color:#005500;border-color:#a0b0c0;border-width:2px} button{border-width:0;color:#123456}");
    const st = try sheet.compute(.{ .tag = "button" });
    try std.testing.expectEqual(Color{ .r = 0x12, .g = 0x34, .b = 0x56 }, st.color.?);
    try std.testing.expectEqual(Color{ .r = 0, .g = 0x55, .b = 0 }, st.background_color.?);
    try std.testing.expectEqual(Color{ .r = 0xa0, .g = 0xb0, .b = 0xc0 }, st.border_color.?);
    try std.testing.expectEqual(@as(u32, 0), st.border_width.?);
}

test "complex selectors, invalid branches, and unsupported units reject within explicit limits" {
    const e = std.testing.expectError;
    try e(error.SelectorLimit, parse("a a a a a a a a a{display:none}"));
    try e(error.SelectorLimit, parse("a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q{display:none}"));
    try e(error.InvalidSyntax, parse("a, {display:none}"));
    try e(error.UnsupportedSelector, parse("a, b:hover {display:none}"));
    try e(error.UnsupportedValue, parse("p{padding:2vw}"));
    try e(error.UnsupportedValue, parse("p{padding:1px 2px 3px 4px 5px}"));
    try e(error.UnsupportedValue, parse("p{margin:2vw}"));
    const prog = try parse("p {width:10px}");
    try e(error.ElementLimit, prog.computeWithContext(.{ .tag = "p" }, &(@as([max_ancestors + 1]Element, @splat(.{ .tag = "p" }))), null));
}

test "attribute token, language tag, prefix, suffix and substring operators" {
    const sheet = try parse("[role~=save]{width:24px}[lang|=en i]{height:48px}[title^=Ready][title$=' file'][title*=the]{color:#152}[title*='']{display:none}");
    const element: Element = .{ .tag = "button", .attributes = &.{
        .{ .name = "role", .value = "preview\tsave" },
        .{ .name = "lang", .value = "EN-US" },
        .{ .name = "title", .value = "Ready the file" },
    } };
    try std.testing.expectEqual(Style{ .color = .{ .r = 17, .g = 85, .b = 34 }, .width = .{ .px = 24 }, .height = .{ .px = 48 } }, try sheet.compute(element));
    try std.testing.expectEqual(Style{}, try sheet.compute(.{ .tag = "button", .attributes = &.{
        .{ .name = "role", .value = "save-as" },
        .{ .name = "lang", .value = "eng" },
        .{ .name = "title", .value = "Ready file" },
    } }));
}

test "16 named RGB colors and shortened hex are case-insensitive opaque colors" {
    const prog = try parse("p {color:RED; background-color:blue; border-color:#1aF}");
    try std.testing.expectEqual(Style{
        .color = .{ .r = 0xff, .g = 0, .b = 0 },
        .background_color = .{ .r = 0, .g = 0, .b = 0xff },
        .border_color = .{ .r = 0x11, .g = 0xaa, .b = 0xff },
    }, try prog.compute(.{ .tag = "p" }));
    try std.testing.expectEqual(Color{ .r = 0, .g = 0, .b = 0, .a = 0 }, (try (try parse("p{color:transparent}")).compute(.{ .tag = "p" })).color.?);
}

test "top-level comments can contain punctuation without creating or splitting rules" {
    const prog = try parse("/* p{display:none}, x */p {color:red}/* } and { */p {color:blue}/* end */");
    try std.testing.expectEqual(Style{ .color = .{ .r = 0, .g = 0, .b = 255 } }, try prog.compute(.{ .tag = "p" }));
    try std.testing.expectError(error.InvalidSyntax, parse("p {display:none} /* not closed"));
}

test "all inherit participates per longhand in source order and importance" {
    const program = try parse("p { color: blue; width: 30px; } .target { all: inherit; color: green; } p { background-color: blue !important; }");
    const parent: Style = .{ .color = try parseColor("red"), .padding_left = .{ .px = 4 } };
    const e: Element = .{ .tag = "p", .classes = &.{"target"} };
    const s = try program.computeWithParent(e, &.{}, null, parent);
    try std.testing.expectEqual(try parseColor("green"), s.color.?);
    try std.testing.expectEqual(@as(?Width, null), s.width);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 4 }), s.padding_left);
    try std.testing.expectEqual(try parseColor("blue"), s.background_color.?);
    const important = try program.computeWithParent(e, &.{}, "all: inherit !important; color: white", parent);
    var expected = parent;
    // The inherited initial value remains an explicit author reset of any
    // UA-installed decorating line on the target.
    expected.text_decoration_line = .none;
    try std.testing.expectEqual(expected, important);
    const specific = try program.computeWithParent(e, &.{}, "all: inherit !important; color: white !important", parent);
    try std.testing.expectEqual(try parseColor("white"), specific.color.?);
    try std.testing.expectError(error.UnsupportedValue, parse("p{all:revert-layer}"));
}

test "relative and absolute widths share a declaration slot and cascade normally" {
    const sheet = try parse("button{width:40%;min-width:20px;max-width:75%}#go{width:90px!important}");
    const elem: Element = .{ .tag = "button", .id = "go" };
    const computed = try sheet.computeWithContext(elem, &.{}, "width:50%;min-width:0");
    try std.testing.expectEqual(Style{ .width = .{ .px = 90 }, .min_width = .{ .px = 0 }, .max_width = .{ .percent = 75 } }, computed);
    const fractional = try (try parse("button{width:12.5%}")).compute(elem);
    try std.testing.expectEqual(@as(?Width, .{ .fractional_percent = .{ .significand = 125, .scale = 1 } }), fractional.width);
    try std.testing.expectEqual(@as(?Width, null), (try (try parse("button{min-width:-10%}")).compute(elem)).min_width);
    try std.testing.expect(!supportsDeclaration("min-width:-10%"));
}

test "color-only background shorthand has the longhand's cascade slot and importance" {
    const prog = try parse("p{background-color:blue!important} p{background:red} .a{background:green!important}");
    try std.testing.expectEqual(try parseColor("blue"), (try prog.compute(.{ .tag = "p" })).background_color.?);
    try std.testing.expectEqual(try parseColor("green"), (try prog.compute(.{ .tag = "p", .classes = &.{"a"} })).background_color.?);
    try std.testing.expect(supportsDeclaration("background:green"));
    try std.testing.expect(!supportsDeclaration("background:green no-repeat"));
    try std.testing.expect(!supportsDeclaration(" "));
}

test "custom names, priority, values and unused fallbacks are resolved before inheritance" {
    const sheet = try parse("body{--Key:green!important;--Key:red;--key:red;--shared:var(--Key)} p{--Key:red;color:var(--shared,var(--key))}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const body: Element = .{ .tag = "body" };
    const styles = try sheet.computeResolved(body, &.{}, null, .{}, arena.allocator());
    const text = try sheet.computeResolved(.{ .tag = "p" }, &.{body}, null, styles, arena.allocator());
    try std.testing.expectEqual(try parseColor("green"), text.style.color.?);
}

test "active variable cycles invalidate cycle members only, and losing declarations stay lost" {
    const sheet = try parse("p{--a:var(--a,red);--safe:green;--b:var(--safe,var(--c));--c:var(--safe,var(--b));color:red;background:var(--a,green);width:var(--b,15px);color:var(--missing)}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const old: Computed = .{ .style = .{ .color = try parseColor("blue") } };
    const actual = try sheet.computeResolved(.{ .tag = "p" }, &.{}, null, old, arena.allocator());
    try std.testing.expectEqual(try parseColor("blue"), actual.style.color.?);
    try std.testing.expectEqual(try parseColor("green"), actual.style.background_color.?);
    try std.testing.expect(actual.style.width == null); // present but invalid computed value, not the 15px fallback.
    try std.testing.expect(actual.custom[0].value == null);
    try std.testing.expectEqualStrings("green", actual.custom[2].value.?);
    try std.testing.expectEqualStrings("green", actual.custom[3].value.?);
}

test "CSS supports validates actual variable grammar and bounded value syntax" {
    try std.testing.expect(supportsDeclaration("--0: a"));
    try std.testing.expect(supportsDeclaration("--0:"));
    try std.testing.expect(supportsDeclaration("color:var(--a)"));
    try std.testing.expect(supportsDeclaration("color:var(--a,(;))"));
    try std.testing.expect(supportsDeclaration("color:var(--a,)"));
    try std.testing.expect(!supportsDeclaration("color:var(--a,!)"));
    try std.testing.expect(!supportsDeclaration("color:var(--a,[))"));
    try std.testing.expect(supportsDeclaration("color:var(--a)red"));
    try std.testing.expect(supportsDeclaration("width:var(--n)px"));
    try std.testing.expect(supportsDeclaration("--tone:{[ var(--a) ]}"));
    try std.testing.expect(supportsDeclaration("color:1px var(--a)var(--b) ! /**/ important"));
    try std.testing.expect(!supportsDeclaration("color:var(--a) !important !important"));
    try std.testing.expect(!supportsDeclaration("color:var(--a, ;)"));
    try std.testing.expect(!supportsDeclaration("unknown:var(--a)"));
    try std.testing.expect(!supportsDeclaration("color:'var(--a)'"));
    try std.testing.expect(!supportsDeclaration("color:url(var(--a))"));
}

test "CDO and CDC are component tokens in supports expressions" {
    try std.testing.expect(supportsDeclaration("color:var(--a) <!--"));
    try std.testing.expect(supportsDeclaration("--c:var(--a) <!--"));
    try std.testing.expect(supportsDeclaration("color:--> var(--a)"));
    try std.testing.expect(!supportsDeclaration("color:var(--a) < ! --"));
}

test "invalid variable declaration does not replace an earlier cascade winner" {
    const a = std.testing.allocator;
    const sheet = try parse("p { --a:green; --a:var(--b,!); --a:var(--b,;); --a:var(--b) !important !important; color:var(--a); color:var(--b,!important); }");
    const result = try sheet.computeResolved(.{ .tag = "p" }, &.{}, null, .{}, a);
    defer a.free(result.custom);
    try std.testing.expectEqual(Color{ .r = 0, .g = 128, .b = 0 }, result.style.color.?);
    _ = try parse("p{color:var(--a)var(--b)}");
}

test "compound variable expansion preserves tokens and inherited value storage" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const sheet = try parse("main{--rgb:rgb(var(--r),0,var(--b));--r:5;--b:10}p{color:var(--rgb);width:20px;width:var(--r)px;}");
    const parent = try sheet.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, arena.allocator());
    try std.testing.expect(parent.custom_storage.len > 0);
    const result = try sheet.computeResolved(.{ .tag = "p" }, &.{.{ .tag = "main" }}, null, parent, arena.allocator());
    try std.testing.expectEqual(Color{ .r = 5, .g = 0, .b = 10 }, result.style.color.?);
    try std.testing.expect(result.style.width == null);
}

test "font cascade computes inherited values before geometry and preserves root basis" {
    const a = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const sheet = try parse(":root{font-size:2rem} section{font-size:75%;width:2em} div{--s:1.5em;font-size:var(--s);width:inherit;height:2rem;margin-left:-.5em}");
    const html: Element = .{ .tag = "html", .root = true };
    const section: Element = .{ .tag = "section" };
    const root = try sheet.computeResolved(html, &.{}, null, .{}, arena.allocator());
    const parent = try sheet.computeResolved(section, &.{html}, null, root, arena.allocator());
    const child = try sheet.computeResolved(.{ .tag = "div" }, &.{ section, html }, null, parent, arena.allocator());
    try std.testing.expectEqual(@as(f64, 32), root.font_px);
    try std.testing.expectEqual(@as(f64, 24), parent.font_px);
    try std.testing.expectEqual(@as(f64, 36), child.font_px);
    try std.testing.expectEqual(@as(?f64, 32), child.root_font_px);
    try std.testing.expectEqual(@as(?Width, .{ .px = 48 }), child.style.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 64 }), child.style.height);
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = -18 }), child.style.margin_left);
}

test "relative overflow and subpixel errors apply only to cascade winners" {
    const e: Element = .{ .tag = "p" };
    const sheet = try parse("p{width:.1em;margin:0 .1rem}p{width:4px;margin:0}");
    try std.testing.expectEqual(@as(?Width, .{ .px = 4 }), (try sheet.compute(e)).width);
    try std.testing.expectError(error.UnsupportedFractionalGeometry, sheet.computeWithContext(e, &.{}, "width:.1rem"));
    try std.testing.expectError(error.ComputedLengthLimit, sheet.computeWithContext(e, &.{}, "width:1e99em"));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, sheet.computeWithContext(e, &.{}, "--n:.1em;width:var(--n)"));
    try std.testing.expectEqual(@as(?PaddingLength, null), (try (try parse("p{padding:-2em}")).compute(e)).padding_top);
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = -32 }), (try (try parse("p{margin:-2em 0}")).compute(e)).margin_top);
}

test "quoted and nested custom values cannot terminate a rule body" {
    const program = try parse("p{--token:\"{;}\";color:#123456}p{background:#882211}");
    const p = try program.compute(.{ .tag = "p" });
    try std.testing.expectEqual(@as(?Color, .{ .r = 0x12, .g = 0x34, .b = 0x56 }), p.color);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0x88, .g = 0x22, .b = 0x11 }), p.background_color);
}

test "used color scheme controls system color after importance and variable substitution" {
    var sheet = try parse("header{color-scheme:only dark!important;color:CanvasText;background:CANVAS} header{color-scheme:light} button{--scheme: light dark; color-scheme:var(--scheme);background-color:buttonface;border-color:Field;color:FieldText}");
    const header: Element = .{ .tag = "header" };
    const button: Element = .{ .tag = "button" };
    const expected_dark: Color = .{ .r = 18, .g = 18, .b = 18 };
    const white: Color = .{ .r = 255, .g = 255, .b = 255 };
    const black: Color = .{ .r = 0, .g = 0, .b = 0 };
    const header_style = try sheet.computeWithContext(header, &.{}, "color-scheme: light");
    try std.testing.expectEqual(.dark, header_style.color_scheme.?);
    try std.testing.expectEqual(expected_dark, header_style.background_color.?);
    try std.testing.expectEqual(white, header_style.color.?);
    const default_button = try sheet.computeWithParent(button, &.{header}, null, header_style);
    try std.testing.expectEqual(.light, default_button.color_scheme.?);
    try std.testing.expectEqual(black, default_button.color.?);
    try std.testing.expectEqual(white, default_button.border_color.?);
    try std.testing.expectEqual(systemRgb(.button_face, .light), default_button.background_color.?);

    sheet.color_scheme_options.preferred = .dark;
    const dark_button = try sheet.computeWithParent(button, &.{header}, null, header_style);
    try std.testing.expectEqual(.dark, dark_button.color_scheme.?);
    try std.testing.expectEqual(white, dark_button.color.?);
    try std.testing.expectEqual(systemRgb(.field, .dark), dark_button.border_color.?);
    try std.testing.expectEqual(systemRgb(.button_face, .dark), dark_button.background_color.?);

    const inherited = try sheet.computeWithParent(.{ .tag = "span" }, &.{header}, "color:inherit;background:Canvas", header_style);
    try std.testing.expectEqual(.dark, inherited.color_scheme.?);
    try std.testing.expectEqual(white, inherited.color.?);
    try std.testing.expectEqual(expected_dark, inherited.background_color.?);

    const normal = try sheet.computeWithParent(.{ .tag = "span" }, &.{header}, "color-scheme:normal;color:inherit;background:Canvas", header_style);
    try std.testing.expectEqual(.light, normal.color_scheme.?);
    try std.testing.expectEqual(white, normal.color.?);
    try std.testing.expectEqual(white, normal.background_color.?);
    const initial = try sheet.computeWithParent(.{ .tag = "span" }, &.{header}, "color-scheme:initial;color:initial", header_style);
    try std.testing.expectEqual(.light, initial.color_scheme.?);
    try std.testing.expectEqual(black, initial.color.?);
    const unset = try sheet.computeWithParent(.{ .tag = "span" }, &.{header}, "color-scheme:unset;color:initial", header_style);
    try std.testing.expectEqual(.dark, unset.color_scheme.?);
    try std.testing.expectEqual(white, unset.color.?);

    const unrelated = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(Style{}, unrelated);
    const plain_system_color = try sheet.computeWithContext(.{ .tag = "p" }, &.{}, "color:CanvasText");
    try std.testing.expectEqual(null, plain_system_color.color_scheme);
    try std.testing.expectEqual(black, plain_system_color.color.?);
}

test "text declarations distinguish explicit inheritance even if absent in parent" {
    const a = std.testing.allocator;
    const p = try parse("");
    const e: Element = .{ .tag = "button" };
    const parent: Computed = .{ .style = .{ .color_scheme = .dark } };
    const no_author = try p.computeResolved(e, &.{}, null, parent, a);
    try std.testing.expect(!no_author.text_color_inherits_parent and no_author.style.color == null);
    const inherited = try p.computeResolved(e, &.{}, "color:unset", parent, a);
    try std.testing.expect(inherited.text_color_inherits_parent and inherited.style.color == null);
    const bad_var = try p.computeResolved(e, &.{}, "color:var(--missing)", parent, a);
    try std.testing.expect(bad_var.text_color_inherits_parent and bad_var.style.color == null);
    const override = try p.computeResolved(e, &.{}, "color:inherit; color:ButtonText", parent, a);
    try std.testing.expect(!override.text_color_inherits_parent and override.style.color != null);
}

test "mixed compact declarations retain ordinary priorities and deferred custom references" {
    const a = std.testing.allocator;
    var storage = std.heap.ArenaAllocator.init(a);
    defer storage.deinit();
    const sheet = try a.create(Program);
    defer a.destroy(sheet);
    const source =
        "main{--a:one;--b:two;color-scheme:light;--c:three;--d:four;" ++
        "--late:blue!important;--e:five;--f:six;color-scheme:dark!important;" ++
        "--g:seven;color:var(--late);--late:red;color-scheme:light;display:block}" ++
        "main{display:none}p{color:var(--late)}";
    try parseCompactInto(source, .linked, sheet, storage.allocator());
    const element: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolvedWithScratch(element, &.{}, null, .{}, storage.allocator(), a);
    try std.testing.expectEqual(.dark, parent.style.color_scheme.?);
    try std.testing.expectEqual(.none, parent.style.display.?);
    const blue: Color = .{ .r = 0, .g = 0, .b = 255 };
    try std.testing.expectEqual(blue, parent.style.color.?);
    const child = try sheet.computeResolvedWithScratch(.{ .tag = "p" }, &.{element}, null, parent, storage.allocator(), a);
    try std.testing.expectEqual(.dark, child.style.color_scheme.?);
    try std.testing.expectEqual(blue, child.style.color.?);
}

test "mixed compact declarations retain independent ordinary and custom caps" {
    const custom = comptime repeat("--token:';:';", max_compact_custom_declarations);
    const ordinary = comptime repeat("display:block;", max_compact_ordinary_declarations);
    const declarations = try parseCompactDeclarations(&(ordinary ++ custom), std.testing.allocator);
    defer std.testing.allocator.free(declarations.compact_custom);
    try std.testing.expectEqual(max_compact_custom_declarations, declarations.compact_custom.len);
    try std.testing.expectEqual(.block, declarations.style.display.?);
    try std.testing.expectError(error.DeclarationLimit, parseCompactDeclarations(&(custom ++ "--one-more:0;".* ++ ordinary), std.testing.allocator));
    try std.testing.expectError(error.DeclarationLimit, parseCompactDeclarations(&(ordinary ++ custom ++ "display:none;".*), std.testing.allocator));
    try std.testing.expectError(error.DeclarationLimit, parseDeclarations(&(ordinary ++ "--a:red;".*)));
}

test "mixed compact declarations reject unsupported ordinary declarations after the legacy limit" {
    const custom = comptime repeat("--token:';:';", max_declarations + 1);
    try std.testing.expectError(error.UnsupportedProperty, parseCompactDeclarations(&(custom ++ "unknown-property:42;".*), std.testing.allocator));
    try std.testing.expectError(error.UnsupportedValue, parseCompactDeclarations(&(custom ++ "color-scheme:99;".*), std.testing.allocator));
    try std.testing.expectError(error.InvalidSyntax, parseCompactDeclarations(&(custom ++ "color-scheme;".*), std.testing.allocator));
}

test "generated targets have isolated selector lists, terminal grammar and type specificity" {
    const program = try parse(
        "main > p, #unused::after {width:12px} " ++
            "p::before {content:normal} " ++
            ".note:BEFORE {content:'';width:14px} " ++
            "p.note::after {content:'not painted'; display:none}",
    );
    try std.testing.expect(program.has_generated);
    try std.testing.expectEqual(@as(u32, 2), program.selectors[2].rank);
    try std.testing.expectEqual(@as(u32, 257), program.selectors[3].rank);
    const origin: Element = .{ .tag = "p", .classes = &.{"note"} };
    const ancestors: []const Element = &.{.{ .tag = "main" }};
    const a = std.testing.allocator;
    const parent = try program.computeResolved(origin, ancestors, null, .{}, a);
    try std.testing.expectEqual(null, parent.style.content);
    try std.testing.expectEqual(Width{ .px = 12 }, parent.style.width.?);
    const before = try program.computeGeneratedWithScratch(.before, origin, ancestors, parent, a, a);
    try std.testing.expect(before.style.content.? == .empty);
    try std.testing.expectEqual(Width{ .px = 14 }, before.style.width.?);
    const after = try program.computeGeneratedWithScratch(.after, origin, ancestors, parent, a, a);
    try std.testing.expect(after.style.content.? == .unrepresented);
    try std.testing.expectEqual(Display.none, after.style.display.?);
    try std.testing.expectEqual(null, after.style.width);
    for ([_][]const u8{
        "p::before.foo{}",  "p::before em{}", "p::after > i{}", "p::before::after{}",
        "p::before(){}",    "p::root{}",      "p:beforex{}",    "p::after[x]{}",
        "p::after:hover{}",
    }) |invalid| try std.testing.expectError(error.UnsupportedSelector, parse(invalid));
}

test "generated content inherits variable environment but not origin content by default" {
    const program = try parse(
        "main {--generate: '';content:'origin'} " ++
            "main::before {content:var(--generate)!important;color:inherit} " ++
            "main::before {content:none}",
    );
    const a = std.testing.allocator;
    const element: Element = .{ .tag = "main" };
    const origin = try program.computeResolved(element, &.{}, "color:red", .{}, a);
    defer a.free(origin.custom);
    defer a.free(origin.custom_storage);
    const before = try program.computeGeneratedWithScratch(.before, element, &.{}, origin, a, a);
    try std.testing.expect(before.style.content.? == .empty);
    try std.testing.expectEqual(origin.style.color, before.style.color);
    const after = try program.computeGeneratedWithScratch(.after, element, &.{}, origin, a, a);
    try std.testing.expectEqual(null, after.style.content);
    const suppressed = try parse("::after {content:initial} ::before {content:unset}");
    const initial = try suppressed.computeGeneratedWithScratch(.after, element, &.{}, origin, a, a);
    try std.testing.expect(initial.style.content.? == .suppressed);
    const unset = try suppressed.computeGeneratedWithScratch(.before, element, &.{}, origin, a, a);
    try std.testing.expect(unset.style.content.? == .suppressed);
}

test "line-height defaults to unauthored normal and explicit normal stays metric dependent" {
    const sheet = try parse("span{line-height:NoRmAl}");
    try std.testing.expectEqual(null, (try sheet.compute(.{ .tag = "main" })).line_height);
    const explicit = (try sheet.compute(.{ .tag = "span" })).line_height.?;
    try std.testing.expectEqual(LineHeight.Used.font_metrics, try explicit.used(16));
}

test "line-height unitless multiplier inherits and uses the child's own font" {
    const sheet = try parse("main{font-size:16px;line-height:1.5} main > span{font-size:30px}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const child = try sheet.computeResolved(.{ .tag = "span" }, &.{main}, null, parent, a);
    try std.testing.expectEqual(LineHeight.Computed{ .number = 1.5 }, child.style.line_height.?);
    try std.testing.expectEqual(LineHeight.Used{ .px = 45 }, try child.style.line_height.?.used(child.font_px));
}

test "line-height percentages resolve after local font-size and inherit frozen pixels" {
    const sheet = try parse("main{line-height:150%;font-size:20px} span{font-size:32px}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const child = try sheet.computeResolved(.{ .tag = "span" }, &.{main}, null, parent, a);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 30 }, parent.style.line_height.?);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 30 }, child.style.line_height.?);
}

test "line-height em rem and absolute units use independent font bases" {
    const sheet = try parse("html{font-size:20px} main{font-size:32px}");
    const a = std.testing.allocator;
    const html: Element = .{ .tag = "html", .root = true };
    const root = try sheet.computeResolved(html, &.{}, "line-height:1.5rem", .{}, a);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 30 }, root.style.line_height.?);
    for ([_]struct { []const u8, f64 }{
        .{ "line-height:.75EM", 24 }, .{ "line-height:1.5rem", 30 }, .{ "line-height:18pt", 24 },
    }) |entry| {
        const child = try sheet.computeResolved(.{ .tag = "main" }, &.{html}, entry[0], root, a);
        try std.testing.expectEqual(LineHeight.Computed{ .px = entry[1] }, child.style.line_height.?);
    }
}

test "line-height CSS wide inheritance initial unset and author-origin revert" {
    const sheet = try parse("main{line-height:40px} p{line-height:12px}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    for ([_][]const u8{ "inherit", "unset", "revert", "/*lead*/inherit/**/" }) |keyword_value| {
        var source: [96]u8 = undefined;
        const inline_value = try std.fmt.bufPrint(&source, "line-height:{s}", .{keyword_value});
        const child = try sheet.computeResolved(.{ .tag = "p" }, &.{main}, inline_value, parent, a);
        try std.testing.expectEqual(LineHeight.Computed{ .px = 40 }, child.style.line_height.?);
    }
    const initial = try sheet.computeResolved(.{ .tag = "p" }, &.{main}, "line-height:initial", parent, a);
    try std.testing.expectEqual(LineHeight.Computed.normal, initial.style.line_height.?);
}

test "line-height revert-layer rolls inline back to stylesheet and unlayered stylesheet back to inherited" {
    const sheet = try parse("main{line-height:40px} p{line-height:12px} p.special{line-height:revert-layer}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const inline_rollback = try sheet.computeResolved(.{ .tag = "p" }, &.{main}, "line-height:revert-layer", parent, a);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 12 }, inline_rollback.style.line_height.?);
    const unlayered_rollback = try sheet.computeResolved(.{ .tag = "p", .classes = &.{"special"} }, &.{main}, "line-height:var(--missing, revert-layer)", parent, a);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 40 }, unlayered_rollback.style.line_height.?);
}

test "line-height variable winners and missing or negative substitutions inherit without restoring losers" {
    const sheet = try parse("main{--leading:125%;line-height:44px} p{font-size:20px;line-height:8px;line-height:var(--leading)}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const main: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const child = try sheet.computeResolved(.{ .tag = "p" }, &.{main}, null, parent, a);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 25 }, child.style.line_height.?);
    for ([_][]const u8{ "line-height:var(--missing)", "line-height:var(--missing,-1)", "line-height:var(--missing,unset)" }) |raw| {
        const inherited = try sheet.computeResolved(.{ .tag = "p" }, &.{main}, raw, parent, a);
        try std.testing.expectEqual(LineHeight.Computed{ .px = 44 }, inherited.style.line_height.?);
    }
}

test "line-height malformed direct values do not replace a winner and supports stays truthful" {
    const a = std.testing.allocator;
    const sheet = try parse("p{line-height:12px;line-height:-1!important;line-height:8 px!important}");
    const p = try sheet.computeResolved(.{ .tag = "p" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 12 }, p.style.line_height.?);
    try std.testing.expect(!supportsDeclaration("line-height:-1"));
    try std.testing.expect(supportsDeclaration("line-height:/**/150%"));
    try std.testing.expect(supportsDeclaration("line-height:revert-layer"));
    const unavailable = try parse("p{line-height:1lh}");
    try std.testing.expectError(error.UncertifiedComputedValue, unavailable.compute(.{ .tag = "p" }));
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeWithContext(.{ .tag = "p" }, &.{}, "line-height:var(--missing, 1lh)"));
}

test "line-height specificity importance inline overrides and computed bounds" {
    const sheet = try parse(".lead{line-height:18px!important} #a{line-height:2000em} p{line-height:9000em}");
    const e: Element = .{ .tag = "p", .id = "a", .classes = &.{"lead"} };
    const winning = try sheet.computeWithContext(e, &.{}, "line-height:20px");
    try std.testing.expectEqual(LineHeight.Computed{ .px = 18 }, winning.line_height.?);
    const inline_winning = try sheet.computeWithContext(e, &.{}, "line-height:20px!important");
    try std.testing.expectEqual(LineHeight.Computed{ .px = 20 }, inline_winning.line_height.?);
    try std.testing.expectError(error.ComputedLineHeightLimit, sheet.compute(.{ .tag = "p" }));
}

test "line-height generated styles inherit the origin and use pseudo-local font-size" {
    const sheet = try parse("main{font-size:20px;line-height:1.5} main::before{font-size:10px}");
    const a = std.testing.allocator;
    const e: Element = .{ .tag = "main" };
    const origin = try sheet.computeResolved(e, &.{}, null, .{}, a);
    const before = try sheet.computeGeneratedWithScratch(.before, e, &.{}, origin, a, a);
    try std.testing.expectEqual(LineHeight.Used{ .px = 15 }, try before.style.line_height.?.used(before.font_px));
}

test "font-family cascades exact Bootstrap body variable stack and value owns expansion bytes" {
    const sheet = try parse(
        ":root{--bs-font-sans-serif:system-ui,-apple-system,\"Segoe UI\",Roboto,\"Helvetica Neue\",\"Noto Sans\",\"Liberation Sans\",Arial,sans-serif,\"Apple Color Emoji\",\"Segoe UI Emoji\",\"Segoe UI Symbol\",\"Noto Color Emoji\";" ++
            "--bs-body-font-family:var(--bs-font-sans-serif)} body{font-family:var(--bs-body-font-family)}",
    );
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const html: Element = .{ .tag = "html", .root = true };
    const body: Element = .{ .tag = "body" };
    const root = try sheet.computeResolved(html, &.{}, null, .{}, arena.allocator());
    const parent = try sheet.computeResolved(body, &.{html}, null, root, arena.allocator());
    const child = try sheet.computeResolved(.{ .tag = "p" }, &.{ body, html }, null, parent, arena.allocator());
    const list = child.style.font_family.?;
    try std.testing.expectEqual(@as(u8, 13), list.count);
    try std.testing.expectEqual(FontFamily.Generic.system_ui, list.at(0).?.generic);
    try std.testing.expectEqualStrings("-apple-system", list.at(1).?.name);
    try std.testing.expectEqualStrings("Segoe UI", list.at(2).?.name);
    try std.testing.expectEqual(FontFamily.Generic.sans_serif, list.at(8).?.generic);
    try std.testing.expectEqualStrings("Noto Color Emoji", list.at(12).?.name);
    const legacy = (try sheet.computeWithContext(body, &.{html}, "--local:'Retained Face';font-family:var(--local)")).font_family.?;
    try std.testing.expectEqualStrings("Retained Face", legacy.at(0).?.name);
}

test "font-family priority rollback and initial preserve authored effects without selecting a face" {
    const sheet = try parse("main{font-family:serif} p{font-family:Fallback} p.layer{font-family:revert-layer} p.important{font-family:cursive!important}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const p: Element = .{ .tag = "p" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    for ([_][]const u8{ "inherit", "unset", "revert", "var(--missing)" }) |value| {
        var buf: [64]u8 = undefined;
        const raw = try std.fmt.bufPrint(&buf, "font-family:{s}", .{value});
        const result = (try sheet.computeResolved(p, &.{main}, raw, parent, a)).style.font_family.?;
        try std.testing.expectEqual(FontFamily.Generic.serif, result.at(0).?.generic);
    }
    const initial = (try sheet.computeResolved(p, &.{main}, "font-family:initial", parent, a)).style.font_family.?;
    try std.testing.expect(initial.isDefault());
    const reverted = (try sheet.computeResolved(p, &.{main}, "font-family:revert-layer", parent, a)).style.font_family.?;
    try std.testing.expectEqualStrings("Fallback", reverted.at(0).?.name);
    const unlayered = (try sheet.computeResolved(.{ .tag = "p", .classes = &.{"layer"} }, &.{main}, null, parent, a)).style.font_family.?;
    try std.testing.expectEqual(FontFamily.Generic.serif, unlayered.at(0).?.generic);
    const winning = (try sheet.computeResolved(.{ .tag = "p", .classes = &.{"important"} }, &.{main}, "font-family:fantasy", parent, a)).style.font_family.?;
    try std.testing.expectEqual(FontFamily.Generic.cursive, winning.at(0).?.generic);
}

test "font-family declaration boundaries protect comment and escaped punctuation without ignoring actual declarations" {
    const sheet = try parse("p{font-family: Foo/*; !*/Bar, a\\;b, \"serif\" !/**/important; width:12px; font-family:low-priority; font-family:invalid,}");
    const result = try sheet.compute(.{ .tag = "p" });
    const list = result.font_family.?;
    try std.testing.expectEqualStrings("Foo Bar", list.at(0).?.name);
    try std.testing.expectEqualStrings("a;b", list.at(1).?.name);
    try std.testing.expectEqualStrings("serif", list.at(2).?.name);
    try std.testing.expectEqual(Width{ .px = 12 }, result.width.?);
    try std.testing.expect(!supportsDeclaration("font-family: serif,"));
    try std.testing.expect(supportsDeclaration("font-family: serif, 'A B'"));
}

test "frozen Bootstrap body font-weight variable computes 400 and undefined alignment inherits" {
    const sheet = try parse(":root{--bs-body-font-weight:400} body{font-weight:var(--bs-body-font-weight);text-align:var(--bs-body-text-align)}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const html: Element = .{ .tag = "html", .root = true };
    const body: Element = .{ .tag = "body" };
    const root = try sheet.computeResolved(html, &.{}, null, .{}, a);
    const computed = try sheet.computeResolved(body, &.{html}, null, root, a);
    try std.testing.expectEqual(@as(?f64, 400), computed.style.font_weight);
    try std.testing.expectEqual(null, computed.style.text_align);
    const aligned_root = try sheet.computeResolved(html, &.{}, "text-align:end", .{}, a);
    const inherited = try sheet.computeResolved(body, &.{html}, null, aligned_root, a);
    try std.testing.expectEqual(TextAlign.end, inherited.style.text_align.?);
}

test "font-weight relative and text-align inherit across normal, pseudo and variable scopes" {
    const sheet = try parse("main{font-weight:550;text-align:RIGHT} span{font-weight:var(--x,bolder)} span::after{font-weight:lighter}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const span: Element = .{ .tag = "span" };
    const root = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const child = try sheet.computeResolved(span, &.{main}, null, root, a);
    try std.testing.expectEqual(@as(?f64, 900), child.style.font_weight);
    try std.testing.expectEqual(TextAlign.right, child.style.text_align.?);
    const after = try sheet.computeGeneratedWithScratch(.after, span, &.{main}, child, a, a);
    try std.testing.expectEqual(@as(?f64, 700), after.style.font_weight);
    try std.testing.expectEqual(TextAlign.right, after.style.text_align.?);
}

test "font-weight and text-align priority CSS wide fallback and rollback honor author-only cascade" {
    const sheet = try parse("main{font-weight:500;text-align:center} p{font-weight:424.5;text-align:right} p.important{font-weight:bold!important;text-align:start!important}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const p: Element = .{ .tag = "p" };
    const root = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const strong = try sheet.computeResolved(.{ .tag = "p", .classes = &.{"important"} }, &.{main}, "font-weight:300;text-align:end", root, a);
    try std.testing.expectEqual(@as(?f64, 700), strong.style.font_weight);
    try std.testing.expectEqual(TextAlign.start, strong.style.text_align.?);
    const inherit = try sheet.computeResolved(p, &.{main}, "font-weight:unset;text-align:revert", root, a);
    try std.testing.expectEqual(@as(?f64, 500), inherit.style.font_weight);
    try std.testing.expectEqual(TextAlign.center, inherit.style.text_align.?);
    const initial = try sheet.computeResolved(p, &.{main}, "font-weight:initial;text-align:initial", root, a);
    try std.testing.expectEqual(@as(?f64, 400), initial.style.font_weight);
    try std.testing.expectEqual(TextAlign.start, initial.style.text_align.?);
    const rollback = try sheet.computeResolved(p, &.{main}, "font-weight:revert-layer;text-align:var(--x,revert-layer)", root, a);
    try std.testing.expectEqual(@as(?f64, 424.5), rollback.style.font_weight);
    try std.testing.expectEqual(TextAlign.right, rollback.style.text_align.?);
}

test "font-weight rejects invalid candidates and text-align rejects unsupported typography" {
    const sheet = try parse("p{font-weight:350;font-weight:1001!important;text-align:LEFT}");
    const valid_style = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(@as(?f64, 350), valid_style.font_weight);
    try std.testing.expectEqual(TextAlign.left, valid_style.text_align.?);
    try std.testing.expect(!supportsDeclaration("font-weight:0"));
    try std.testing.expect(!supportsDeclaration("font-weight:5px"));
    try std.testing.expect(supportsDeclaration("font-weight:424.5"));
    try std.testing.expect(supportsDeclaration("text-align:justify"));
    try std.testing.expect(!supportsDeclaration("text-align:auto"));
    try std.testing.expect(supportsDeclaration("text-align:end"));
    try std.testing.expectError(error.UnsupportedValue, parse("p{text-align:match-parent}"));
    try std.testing.expectEqual(TextAlign.justify, (try sheet.computeWithContext(.{ .tag = "p" }, &.{}, "text-align:var(--x,justify)")).text_align.?);
}

test "static touch and text-inflation identities preserve exact frozen Bootstrap body declaration envelope" {
    const sheet = try parse(
        "body{margin:0;font-family:var(--bs-body-font-family);font-size:var(--bs-body-font-size);font-weight:var(--bs-body-font-weight);" ++
            "line-height:var(--bs-body-line-height);color:var(--bs-body-color);text-align:var(--bs-body-text-align);" ++
            "background-color:var(--bs-body-bg);-webkit-text-size-adjust:100%;-webkit-tap-highlight-color:transparent}",
    );
    const result = try sheet.compute(.{ .tag = "body" });
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = 0 }), result.margin_top);
    try std.testing.expectEqual(null, result.font_weight);
    try std.testing.expectEqual(null, result.text_align);
    const baseline = try parse("body{width:20px}");
    const identity = try parse("body{width:20px;-webkit-text-size-adjust:100% !important;-webkit-tap-highlight-color:TRANSPARENT}");
    try std.testing.expectEqual(try baseline.compute(.{ .tag = "body" }), try identity.compute(.{ .tag = "body" }));
}

test "static identities do not admit other values, conditional capabilities or extra ordinary declarations" {
    for ([_][]const u8{
        "-webkit-text-size-adjust:auto",    "-webkit-text-size-adjust:115%",   "-webkit-text-size-adjust:var(--factor,100%)",
        "-webkit-text-size-adjust:inherit", "-webkit-tap-highlight-color:red", "-webkit-tap-highlight-color:rgba(0,0,0,0)",
    }) |raw| try std.testing.expectError(error.UnsupportedValue, checkInline(raw));
    try std.testing.expect(!supportsDeclaration("-webkit-text-size-adjust:100%"));
    try std.testing.expect(!supportsDeclaration("-webkit-text-size-adjust:none"));
    try std.testing.expect(!supportsDeclaration("-webkit-tap-highlight-color:transparent"));
    const ordinary = try parse("p{font-size:13.6px;line-height:24px}");
    const suppressed = try parse("p{font-size:13.6px;line-height:24px;-webkit-text-size-adjust:NONE !important}");
    try std.testing.expectEqual(try ordinary.compute(.{ .tag = "p" }), try suppressed.compute(.{ .tag = "p" }));
    const linked = try std.testing.allocator.create(Program);
    defer std.testing.allocator.destroy(linked);
    try parseInto("p{text-size-adjust:none}", .archive_certified_linked, linked);
    try std.testing.expectError(error.UnsupportedValue, parseInto("p{text-size-adjust:120%}", .archive_certified_linked, linked));
    try std.testing.expectError(error.DeclarationLimit, parse("p{-webkit-text-size-adjust:100%;-webkit-text-size-adjust:100%;-webkit-tap-highlight-color:transparent}"));
    try std.testing.expectError(error.DeclarationLimit, parse("p{width:1px;width:1px;width:1px;width:1px;width:1px;width:1px;width:1px;width:1px;-webkit-text-size-adjust:100%;width:1px}"));
}

test "exact Bootstrap hr border reset top variable currentColor and opacity compute together" {
    const sheet = try parse(":root{--bs-border-width:1px} hr{margin:1rem 0;color:inherit;border:0;border-top:var(--bs-border-width) solid;opacity:.25}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const html: Element = .{ .tag = "html", .root = true };
    const root = try sheet.computeResolved(html, &.{}, "color:#234567", .{}, a);
    const hr = try sheet.computeResolved(.{ .tag = "hr" }, &.{html}, null, root, a);
    const borders = hr.style.borders.?;
    try std.testing.expectEqual(@as(u4, 15), borders.style_explicit_mask);
    try std.testing.expectEqual(BorderEdge{ .width = 1, .style = .solid, .color = .current_color }, borders.get(.top));
    for ([_]BorderSide{ .right, .bottom, .left }) |side| try std.testing.expectEqual(BorderEdge{}, borders.get(side));
    try std.testing.expectEqual(@as(?f64, 0.25), hr.style.opacity);
    try std.testing.expectEqual(root.style.color, hr.style.color);
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = 16 }), hr.style.margin_top);
    try std.testing.expectEqual(null, hr.style.border_width);
}

test "border longhands share independent per-side winners with symmetric shorthands" {
    const sheet = try parse("p{border:2px solid #112233;border-width:1px 2px 3px 4px;border-top-color:currentColor!important;border-right-color:transparent;border-left-style:hidden} .high{border-bottom:medium solid rgb(10 20 30)}");
    const p: Element = .{ .tag = "p", .classes = &.{"high"} };
    const style = try sheet.computeWithContext(p, &.{}, "border-top:thick solid red");
    const borders = style.borders.?;
    try std.testing.expectEqual(@as(u4, 15), borders.style_explicit_mask);
    try std.testing.expectEqual(BorderEdge{ .width = 5, .style = .solid, .color = .current_color }, borders.get(.top));
    try std.testing.expectEqual(BorderEdge{ .width = 2, .style = .solid, .color = .transparent }, borders.get(.right));
    try std.testing.expectEqual(BorderEdge{ .width = 3, .style = .solid, .color = .{ .rgb = .{ .r = 10, .g = 20, .b = 30 } } }, borders.get(.bottom));
    try std.testing.expectEqual(@as(u32, 0), borders.get(.left).width);
    try std.testing.expectEqual(BorderStyle.hidden, borders.get(.left).style);
}

test "borders keep contextual color and style certainty separate from legacy symmetric values" {
    const sheet = try parse("p{border-width:2px;border-color:blue} hr{border-top:solid} b{border-top:inherit}");
    const a = std.testing.allocator;
    const p = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(null, p.borders);
    try std.testing.expectEqual(@as(?u32, 2), p.border_width);
    const hr: Element = .{ .tag = "hr" };
    const top = try sheet.computeResolved(hr, &.{}, null, .{}, a);
    try std.testing.expectEqual(@as(u4, 1), top.style.borders.?.style_explicit_mask);
    try std.testing.expectEqual(@as(u32, 3), top.style.borders.?.get(.top).width);
    const child = try sheet.computeResolved(.{ .tag = "b" }, &.{hr}, "color:red", top, a);
    try std.testing.expectEqual(BorderColor.current_color, child.style.borders.?.get(.top).color);
    try std.testing.expectEqual(@as(u4, 1), child.style.borders.?.style_explicit_mask);
    const reverted = try sheet.computeWithContext(hr, &.{}, "border-top:revert");
    try std.testing.expectEqual(@as(u4, 0), reverted.borders.?.style_explicit_mask);
}

test "border dot and dash styles stay distinct and unsupported edges fail closed" {
    // Dotted is now a real typed style. The painter still owns shape
    // admission and must not convert it into a solid or dashed edge.
    const dotted = try parse("hr{border:1px dotted #123456}");
    const dot_style = try dotted.compute(.{ .tag = "hr" });
    for (dot_style.borders.?.edges) |edge|
        try std.testing.expectEqual(BorderEdge{ .width = 1, .style = .dotted, .color = .{ .rgb = .{ .r = 0x12, .g = 0x34, .b = 0x56 } } }, edge);
    // Wavy is not a supported border line style; duplicates also refuse.
    try std.testing.expectError(error.UnsupportedValue, checkInline("border:1px wavy"));
    try checkInline("border:1px dotted solid"); // definitely invalid; never an applied declaration
    try std.testing.expectEqual(DeclarationEvidence.rejected, declarationEvidence("border:1px dotted solid"));
    const dashed = try parse("hr{border:1px dashed}");
    const dash_style = try dashed.compute(.{ .tag = "hr" });
    try std.testing.expectEqual(BorderEdge{ .width = 1, .style = .dashed }, dash_style.borders.?.get(.top));
    const sheet = try parse("hr{border:.5px solid}");
    try std.testing.expectError(error.UnsupportedFractionalGeometry, sheet.compute(.{ .tag = "hr" }));
    try std.testing.expect(supportsDeclaration("border-top:var(--w, 1px) solid"));
    try std.testing.expect(!supportsDeclaration("border-image:red"));
}

test "painted double and bevel sides keep independent styles and used widths" {
    const sheet = try parse("section {border-style: double groove ridge inset; border-width: 7px 5px 4px 2px} p{border-bottom:6px outset; border-left:7px hidden}");
    const section = try sheet.compute(.{ .tag = "section" });
    for ([_]BorderStyle{ .double, .groove, .ridge, .inset }, [_]u32{ 7, 5, 4, 2 }, std.enums.values(BorderSide)) |stroke, width, side| {
        try std.testing.expectEqual(BorderEdge{ .width = width, .style = stroke }, section.borders.?.get(side));
    }
    const paragraph = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(BorderEdge{ .width = 6, .style = .outset }, paragraph.borders.?.get(.bottom));
    try std.testing.expectEqual(BorderEdge{ .style = .hidden }, paragraph.borders.?.get(.left));
}

test "opacity clamps CSS numbers and percentages and is not inherited by default" {
    const sheet = try parse("main{opacity:25%} p{opacity:.9} .strong{opacity:-12%!important}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    try std.testing.expectEqual(@as(?f64, 0.25), parent.style.opacity);
    try std.testing.expectEqual(null, (try sheet.computeResolved(.{ .tag = "aside" }, &.{main}, null, parent, a)).style.opacity);
    for ([_]struct { []const u8, f64 }{
        .{ "opacity:inherit", 0.25 },     .{ "opacity:initial", 1 }, .{ "opacity:2.5", 1 },
        .{ "opacity:-1.3", 0 },           .{ "opacity:+5e1%", 0.5 }, .{ "opacity:var(--missing, 33%)", 0.33 },
        .{ "opacity:var(--missing)", 1 }, .{ "opacity:unset", 1 },   .{ "opacity:revert-layer", 0.9 },
        .{ "opacity:2px", 0.9 },
    }) |value| {
        const child = try sheet.computeResolved(.{ .tag = "p" }, &.{main}, value[0], parent, a);
        try std.testing.expectEqual(@as(?f64, value[1]), child.style.opacity);
    }
    const strong = try sheet.computeResolved(.{ .tag = "p", .classes = &.{"strong"} }, &.{main}, "opacity:1", parent, a);
    try std.testing.expectEqual(@as(?f64, 0), strong.style.opacity);
    try std.testing.expect(!supportsDeclaration("opacity:calc(.5)"));
    try std.testing.expect(!supportsDeclaration("opacity:1px"));
    try std.testing.expect(supportsDeclaration("opacity:105%"));
}

test "frozen Bootstrap heading selector list admits all twelve alternatives with branch-specific specificity" {
    const selector = ".h1,.h2,.h3,.h4,.h5,.h6,h1,h2,h3,h4,h5,h6";
    const sheet = try parse(selector ++ "{width:12px} .override{width:18px} h3{width:21px}");
    try std.testing.expectEqual(@as(usize, 14), sheet.selectors_count);
    for ([_][]const u8{ "h1", "h2", "h4", "h5", "h6" }) |tag| {
        const matched = try sheet.compute(.{ .tag = tag });
        try std.testing.expectEqual(Width{ .px = 12 }, matched.width.?);
        const override = try sheet.compute(.{ .tag = tag, .classes = &.{"override"} });
        // The unmatched class branches do not contribute specificity.
        try std.testing.expectEqual(Width{ .px = 18 }, override.width.?);
    }
    const h3_type = try sheet.compute(.{ .tag = "h3" });
    try std.testing.expectEqual(Width{ .px = 21 }, h3_type.width.?);
    const h3_class = try sheet.compute(.{ .tag = "h3", .classes = &.{"h3"} });
    try std.testing.expectEqual(Width{ .px = 12 }, h3_class.width.?);
    const matching_class_only = try sheet.compute(.{ .tag = "p", .classes = &.{"h6"} });
    try std.testing.expectEqual(Width{ .px = 12 }, matching_class_only.width.?);
    const unrelated = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(null, unrelated.width);
}

test "sixteen alternatives are exact and aggregate selector and invalid-list bounds remain strict" {
    const sixteen = "a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p";
    const rule = sixteen ++ "{display:block}";
    const sheet = try parse(rule);
    try std.testing.expectEqual(@as(usize, 16), sheet.selectors_count);
    try std.testing.expectError(error.SelectorLimit, parse(sixteen ++ ",q{display:block}"));
    const four = try parse(rule ++ rule ++ rule ++ rule);
    try std.testing.expectEqual(max_program_selectors, four.selectors_count);
    try std.testing.expectError(error.SelectorLimit, parse(rule ++ rule ++ rule ++ rule ++ "z{}"));
    try std.testing.expectError(error.InvalidSyntax, parse("a,b, {display:none}"));
    try std.testing.expectError(error.UnsupportedSelector, parse("a,b:hover,c{display:none}"));
}

test "responsive Bootstrap font-size cascade uses the requested viewport and fractional inherited metrics" {
    const frozen = ".h1,h1{font-size:calc(1.375rem + 1.5vw)}.h2,h2{font-size:calc(1.325rem + .9vw)}.h3,h3{font-size:calc(1.3rem + .6vw)}.h4,h4{font-size:calc(1.275rem + .3vw)}";
    var sheet = try parse(frozen ++ "h1{line-height:1.2} span{width:1rem}");
    const e: Element = .{ .tag = "h1" };
    const a = std.testing.allocator;
    try std.testing.expectError(error.MissingFontViewport, sheet.compute(e));
    for ([_]struct { u32, f64 }{ .{ 360, 27.4 }, .{ 768, 33.52 }, .{ 1199, 39.985 } }) |probe| {
        sheet.font_viewport = .{ .width = probe[0], .height = 800 };
        const html: Element = .{ .tag = "html", .root = true };
        const root = try sheet.computeResolved(html, &.{}, null, .{}, a);
        const h1 = try sheet.computeResolved(e, &.{html}, null, root, a);
        try std.testing.expectApproxEqAbs(probe[1], h1.font_px, 1e-10);
        try std.testing.expectApproxEqAbs(probe[1] * 1.2, (try h1.style.line_height.?.used(h1.font_px)).px, 1e-10);
        const child = try sheet.computeResolved(.{ .tag = "span" }, &.{ e, html }, null, h1, a);
        try std.testing.expectEqual(Width{ .px = 16 }, child.style.width.?);
        try std.testing.expectApproxEqAbs(probe[1], child.font_px, 1e-10);
    }
    // Media flattening selects this fixed above-breakpoint override upstream.
    try sheet.replace(frozen ++ "h1{font-size:2.5rem}");
    try std.testing.expectEqual(@as(?f64, 40), (try sheet.compute(e)).font_size);
    try std.testing.expectEqual(@as(u32, 1199), sheet.font_viewport.?.width);
}

test "font-size calc variables and parent/root/viewport bases compute before dependent longhands" {
    var sheet = try parse(":root{font-size:calc(1rem + 2vw)} section{--relsize:calc(50% + 1rem + 1vh);font-size:var(--relsize)} p{font-size:calc(1em + 1vw);line-height:150%}");
    sheet.font_viewport = .{ .width = 400, .height = 800 };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const html: Element = .{ .tag = "html", .root = true };
    const root = try sheet.computeResolved(html, &.{}, null, .{}, a);
    try std.testing.expectEqual(@as(f64, 24), root.font_px);
    const section: Element = .{ .tag = "section" };
    const parent = try sheet.computeResolved(section, &.{html}, null, root, a);
    try std.testing.expectEqual(@as(f64, 44), parent.font_px);
    const p = try sheet.computeResolved(.{ .tag = "p" }, &.{ section, html }, null, parent, a);
    try std.testing.expectEqual(@as(f64, 48), p.font_px);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 72 }, p.style.line_height.?);
}

test "font-size invalid direct math loses and invalid substitution inherits; unsupported dimensions fail closed" {
    const sheet = try parse("main{font-size:18px} p{font-size:20px;font-size:calc(2px +3px)!important}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const paragraph: Element = .{ .tag = "p" };
    try std.testing.expectEqual(@as(f64, 20), (try sheet.computeResolved(paragraph, &.{main}, null, parent, a)).font_px);
    try std.testing.expectEqual(@as(f64, 18), (try sheet.computeResolved(paragraph, &.{main}, "font-size:var(--missing,calc(1px + 2))", parent, a)).font_px);
    try std.testing.expectEqual(@as(f64, 0), (try sheet.computeResolved(paragraph, &.{main}, "font-size:calc(1px - 1rem)", parent, a)).font_px);
    const dynamic = try parse("p{font-size:10dvw}");
    try std.testing.expectError(error.MissingFontViewport, dynamic.compute(paragraph));
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeWithContext(paragraph, &.{}, "font-size:var(--missing,calc(20vi))"));
    try std.testing.expect(!supportsDeclaration("font-size:calc(1px + 2)"));
    try std.testing.expect(supportsDeclaration("font-size:calc(1.375rem + 1.5vw)"));
}

test "authored weight provenance separates universal own weight explicit inheritance and UA rollback" {
    const sheet = try parse("*{font-weight:400} h2{font-weight:revert} h3{font-weight:inherit}");
    const a = std.testing.allocator;
    const parent: Computed = .{ .style = .{ .font_weight = 500 } };
    const no_author = try (try parse("")).computeResolved(.{ .tag = "h1" }, &.{}, null, parent, a);
    try std.testing.expect(!no_author.font_weight_authored);
    const normal = try sheet.computeResolved(.{ .tag = "h1" }, &.{}, null, parent, a);
    try std.testing.expect(normal.font_weight_authored);
    const reverted = try sheet.computeResolved(.{ .tag = "h2" }, &.{}, "font-weight:revert-layer", parent, a);
    try std.testing.expect(!reverted.font_weight_authored);
    const inherited = try sheet.computeResolved(.{ .tag = "h3" }, &.{}, "font-weight:revert-layer", parent, a);
    try std.testing.expect(inherited.font_weight_authored);
    try std.testing.expectEqual(@as(?f64, 500), inherited.style.font_weight);
    const var_invalid = try sheet.computeResolved(.{ .tag = "h2" }, &.{}, "font-weight:var(--undefined)", parent, a);
    try std.testing.expect(var_invalid.font_weight_authored);
}

test "exact Bootstrap link rule computes opaque RGB and authored underline from its variable triplet" {
    const sheet = try parse(
        ":root{--bs-link-color-rgb:13,110,253}[data-bs-theme=dark]{--bs-link-color-rgb:110,168,254}" ++
            "a{color:rgba(var(--bs-link-color-rgb),var(--bs-link-opacity,1));text-decoration:underline}",
    );
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const Attribute, Color }{
        .{ &.{}, .{ .r = 13, .g = 110, .b = 253 } },
        .{ &.{.{ .name = "data-bs-theme", .value = "dark" }}, .{ .r = 110, .g = 168, .b = 254 } },
    }) |entry| {
        const html: Element = .{ .tag = "html", .root = true, .attributes = entry[0] };
        const root = try sheet.computeResolved(html, &.{}, null, .{}, a);
        const link = try sheet.computeResolved(.{ .tag = "a" }, &.{html}, null, root, a);
        try std.testing.expectEqual(entry[1], link.style.color.?);
        try std.testing.expectEqual(TextDecorationLine.underline, link.style.text_decoration_line.?);
        const opaque_override = try sheet.computeResolved(.{ .tag = "a" }, &.{html}, "--bs-link-opacity:150%", root, a);
        try std.testing.expectEqual(entry[1], opaque_override.style.color.?);
        try std.testing.expectError(error.UnsupportedAlphaColor, sheet.computeResolved(.{ .tag = "a" }, &.{html}, "--bs-link-opacity:.5", root, a));
    }
}

test "RGB cascade recovers from invalid syntax but refuses actual translucent colors instead of inheriting them" {
    const sheet = try parse("main{color:green}p{color:red;color:rgb(1,2%,3)!important;color:var(--requested,red)}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const main: Element = .{ .tag = "main" };
    const p: Element = .{ .tag = "p" };
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, a);
    const unaffected = try sheet.computeResolved(p, &.{main}, null, parent, a);
    try std.testing.expectEqual(try parseColor("red"), unaffected.style.color.?);
    const invalid = try sheet.computeResolved(p, &.{main}, "--requested:rgb(1,2%,3)", parent, a);
    try std.testing.expectEqual(parent.style.color, invalid.style.color);
    try std.testing.expect(invalid.text_color_inherits_parent);
    try std.testing.expectError(error.UnsupportedAlphaColor, sheet.computeResolved(p, &.{main}, "--requested:rgba(1,2,3,.1)", parent, a));
    try std.testing.expectError(error.UnsupportedAlphaColor, parse("p{color:rgb(1 2 3 / 75%)}"));
    try std.testing.expect(!supportsDeclaration("color:rgb(1,2%,3)"));
    try std.testing.expect(supportsDeclaration("color:rgb(1/**/2/**/3/100%)"));
}

test "decoration values cascade across shorthand longhand and variables without pretending paint inheritance" {
    const sheet = try parse("main{text-decoration:currentColor solid underline auto} span.special{text-decoration:underline!important}");
    const a = std.testing.allocator;
    const main: Element = .{ .tag = "main" };
    const root = try sheet.computeResolved(main, &.{}, null, .{}, a);
    try std.testing.expectEqual(TextDecorationLine.underline, root.style.text_decoration_line.?);
    const ordinary = try sheet.computeResolved(.{ .tag = "span" }, &.{main}, null, root, a);
    try std.testing.expectEqual(null, ordinary.style.text_decoration_line);
    const inherited = try sheet.computeResolved(.{ .tag = "span" }, &.{main}, "text-decoration-line:inherit", root, a);
    try std.testing.expectEqual(TextDecorationLine.underline, inherited.style.text_decoration_line.?);
    const author_absent = try sheet.computeResolved(.{ .tag = "a" }, &.{}, "text-decoration:inherit", .{}, a);
    try std.testing.expectEqual(TextDecorationLine.none, author_absent.style.text_decoration_line.?);
    const strong = try sheet.computeResolved(.{ .tag = "span", .classes = &.{"special"} }, &.{main}, "text-decoration-line:none", root, a);
    try std.testing.expectEqual(TextDecorationLine.underline, strong.style.text_decoration_line.?);
    const explicit = try sheet.computeResolved(.{ .tag = "span", .classes = &.{"special"} }, &.{main}, "text-decoration:var(--missing,none)!important", root, a);
    try std.testing.expectEqual(TextDecorationLine.none, explicit.style.text_decoration_line.?);
    try std.testing.expectError(error.UnsupportedValue, parse("p{text-decoration:underline dotted}"));
    try std.testing.expect(supportsDeclaration("text-decoration:underline red"));
    try std.testing.expectError(error.UnsupportedValue, parse("p{text-decoration-line:line-through}"));
    try std.testing.expect(supportsDeclaration("text-decoration:var(--line)"));
    try std.testing.expect(!supportsDeclaration("text-decoration-line:none underline"));
}

test "negated attribute selectors use actual absence, not empty values, and compose by class specificity" {
    const sheet = try parse("a:not([href]):NOT( [class] ) { width:12px } a.note{width:18px} a{width:30px}");
    const plain = try sheet.compute(.{ .tag = "a" });
    try std.testing.expectEqual(Width{ .px = 12 }, plain.width.?);
    const empty_href = try sheet.compute(.{ .tag = "a", .attributes = &.{.{ .name = "HREF" }} });
    try std.testing.expectEqual(Width{ .px = 30 }, empty_href.width.?);
    const empty_class = try sheet.compute(.{ .tag = "a", .attributes = &.{.{ .name = "class" }} });
    try std.testing.expectEqual(Width{ .px = 30 }, empty_class.width.?);
    const matching_class = try sheet.compute(.{ .tag = "a", .classes = &.{"note"}, .attributes = &.{.{ .name = "class", .value = "note" }} });
    try std.testing.expectEqual(Width{ .px = 18 }, matching_class.width.?);
    try std.testing.expectEqual(@as(u32, 513), sheet.selectors[0].rank);
}

test "negated attributes honor case flags and do not broaden unsupported argument lists or functions" {
    const sheet = try parse("main > a:not([data-mode='inert' i]), button {width:5px}");
    const info: Element = .{ .tag = "main" };
    const live = try sheet.computeWithContext(.{ .tag = "a", .attributes = &.{.{ .name = "data-mode", .value = "active" }} }, &.{info}, null);
    try std.testing.expectEqual(Width{ .px = 5 }, live.width.?);
    const dead = try sheet.computeWithContext(.{ .tag = "a", .attributes = &.{.{ .name = "data-mode", .value = "INERT" }} }, &.{info}, null);
    try std.testing.expectEqual(null, dead.width);
    for ([_][]const u8{ "a:not ([href]){}", "a::not([href]){}", "input:not([type=BUTTON]){}" }) |invalid| {
        try std.testing.expectError(error.UnsupportedSelector, parse(invalid));
    }
}

test "bounded flex row declaration computes gap shorthand longhand precedence and alignment components" {
    const sheet = try parse(".row {display:flex; flex-flow:row nowrap; gap:9px 20px; justify-content:space-between; align-items:center;} .row{column-gap:14px!important}");
    const row = try sheet.computeWithContext(.{ .tag = "main", .classes = &.{"row"} }, &.{}, "column-gap:17px");
    try std.testing.expectEqual(Display.flex, row.display.?);
    try std.testing.expectEqual(FlexDirection.row, row.flex_direction.?);
    try std.testing.expectEqual(FlexWrap.nowrap, row.flex_wrap.?);
    try std.testing.expectEqual(JustifyContent.space_between, row.justify_content.?);
    try std.testing.expectEqual(AlignItems.center, row.align_items.?);
    try std.testing.expectEqual(@as(?u32, 9), row.row_gap);
    try std.testing.expectEqual(@as(u32, 14), row.flexGridColumnGap());
}

test "flex and gap shorthands resolve variables as one recipe with real font bases and independent winners" {
    const sheet = try parse(".row{--flow:row wrap;--gaps:.5em 1rem;display:flex;flex-flow:var(--flow);gap:var(--gaps);font-size:20px} .row{flex-wrap:nowrap!important;row-gap:2px}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const html: Element = .{ .tag = "html", .root = true };
    const root = try sheet.computeResolved(html, &.{}, "font-size:16px", .{}, a);
    const row = try sheet.computeResolved(.{ .tag = "main", .classes = &.{"row"} }, &.{html}, null, root, a);
    try std.testing.expectEqual(FlexDirection.row, row.style.flex_direction.?);
    try std.testing.expectEqual(FlexWrap.nowrap, row.style.flex_wrap.?);
    try std.testing.expectEqual(@as(?u32, 2), row.style.row_gap);
    try std.testing.expectEqual(@as(u32, 16), row.style.flexGridColumnGap());
    try std.testing.expect(supportsDeclaration("gap:var(--x)"));
    try std.testing.expect(supportsDeclaration("flex-flow:var(--x)"));
    try std.testing.expect(!supportsDeclaration("gap:inherit 2px"));
}

test "unsupported flex properties and gap effects refuse rather than falling through ordinary layout" {
    const inline_flex = try (try parse("span{display:inline-flex}")).compute(.{ .tag = "span" });
    try std.testing.expectEqual(@as(?Display, .inline_flex), inline_flex.display);
    for ([_][]const u8{ "gap:12%", "justify-content:safe center", "align-items:last baseline" }) |unsupported| {
        try std.testing.expectError(error.UnsupportedValue, checkInline(unsupported));
    }
    for ([_][]const u8{ "flex:1 2 3 4", "flex-grow:-2", "order:1.1", "flex-shrink:negative", "flex-basis:max-content" }) |unsupported| {
        try std.testing.expectError(error.UnsupportedValue, checkInline(unsupported));
    }
    // Valid authored calc with a percent is recognized, but still cannot
    // certify a used gap without its cyclic sizing semantics.
    try checkInline("row-gap:calc(10px + 4%)");
    const calc_percent = try parse("main{display:flex;row-gap:calc(10px + 4%)}");
    try std.testing.expectError(error.UncertifiedComputedValue, calc_percent.compute(.{ .tag = "main" }));
    const sheet = try parse("main{display:flex;gap:.5px}");
    try std.testing.expectError(error.UnsupportedFractionalGeometry, sheet.compute(.{ .tag = "main" }));
    const nonpercent = try parse("main{display:flex;gap:var(--g,8%)}");
    try std.testing.expectError(error.UncertifiedComputedValue, nonpercent.compute(.{ .tag = "main" }));
    const initial = try (try parse("main{display:flex;gap:14px;row-gap:normal;column-gap:unset}")).compute(.{ .tag = "main" });
    try std.testing.expectEqual(@as(?u32, 0), initial.row_gap);
    try std.testing.expectEqual(Columns.Gap.normal, initial.column_gap.?);
}

test "siblings are constrained by their parent and structural positions count elements" {
    var prior: Element = .{ .tag = "span", .first_child = true };
    var between: Element = .{ .tag = "i", .previous_element = &prior };
    var target: Element = .{ .tag = "span", .last_child = true, .previous_element = &between };
    prior.next_element = &between;
    between.next_element = &target;
    const parents = [_]Element{.{ .tag = "main" }};
    const sheet = try parse("main > span + i ~ span:nth-child(2n+1):nth-last-of-type(1){width:25px} span:nth-of-type(2){height:7px} span + span{width:70px} span:only-of-type{height:66px}");
    const computed = try sheet.computeWithContext(target, &parents, null);
    try std.testing.expectEqual(@as(u32, 25), computed.width.?.px);
    try std.testing.expectEqual(@as(?Height, .{ .px = 7 }), computed.height);
}

test "nth rejects unsupported or malformed grammar and wrong negative progressions do not match" {
    for ([_][]const u8{ "p:nth-of-type(2n of p){}", "p:nth-child(2 n){}", "p:nth-child(n + -2){}", "p:nth-child(n+){}", "p ~~ p{}" }) |source| {
        try std.testing.expectError(error.UnsupportedSelector, parse(source));
    }
    var fuel: usize = 100;
    try std.testing.expect(!try (Nth{ .a = -2, .b = 2, .kind = .child }).matches(.{ .tag = "p" }, &.{}, &fuel));
    try std.testing.expect(try (Nth{ .a = -2, .b = 3, .kind = .child }).matches(.{ .tag = "p" }, &.{}, &fuel));
}

test "compound is where not choose cascade specificity and preserve conjunction" {
    const sheet = try parse("div:is(.a,#never) {width:15px} div.where {width:30px} div:where(.a,#id) {height:17px} div {height:19px} div:not(.b,span) {max-width:24px}");
    const got = try sheet.compute(.{ .tag = "div", .classes = &.{ "a", "where" } });
    try std.testing.expectEqual(@as(u32, 15), got.width.?.px);
    try std.testing.expectEqual(@as(?Height, .{ .px = 19 }), got.height);
    try std.testing.expectEqual(@as(u32, 24), got.max_width.?.px);
    const excluded = try sheet.compute(.{ .tag = "div", .classes = &.{"b"} });
    try std.testing.expectEqual(null, excluded.max_width);
    for ([_][]const u8{ "div:is(.a,:hover){}", "div:not(.a,){}", "div:where([type=foo]){}" }) |css|
        try std.testing.expectError(error.UnsupportedSelector, parse(css));
}

test "flex shorthand resolves independently, honors CSS-wide resets, and computes negative order" {
    const sheet = try parse("main{--s:2 .5 30px;flex:var(--s);flex-shrink:1;order:-2;align-self:flex-end}");
    const result = try sheet.compute(.{ .tag = "main" });
    try std.testing.expectEqual(@as(f64, 2), result.flex_grow.?);
    try std.testing.expectEqual(@as(f64, 1), result.flex_shrink.?);
    try std.testing.expectEqualDeep(FlexBasis{ .px = 30 }, result.flex_basis.?);
    try std.testing.expectEqual(@as(i32, -2), result.order.?);
    try std.testing.expectEqual(AlignSelf.flex_end, result.align_self.?);
    const reset = try (try parse("main{flex:3 0 20px;flex:unset}")).compute(.{ .tag = "main" });
    try std.testing.expectEqual(@as(f64, 0), reset.flex_grow.?);
    try std.testing.expectEqual(@as(f64, 1), reset.flex_shrink.?);
    try std.testing.expectEqualDeep(FlexBasis.auto, reset.flex_basis.?);
}

test "margin shorthand retains auto, signed percentages and computed font lengths" {
    const sheet = try parse("div{font-size:12px;margin:auto 25% -.5em; margin-left:auto} .reset{margin-left:initial}");
    const normal = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?MarginLength, .auto), normal.margin_top);
    try std.testing.expectEqual(@as(?MarginLength, .{ .percent = 25 }), normal.margin_right);
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = -6 }), normal.margin_bottom);
    try std.testing.expectEqual(@as(?MarginLength, .auto), normal.margin_left);
    const reset = try sheet.compute(.{ .tag = "div", .classes = &.{"reset"} });
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = 0 }), reset.margin_left);
    const zero = try (try parse("div{height:0}")).compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?Height, .{ .px = 0 }), zero.height);
}

test "block height and its constraints retain independent typed bases and CSS-wide resets" {
    const sheet = try parse("section{--floor:2em;font-size:12px;height:50%;min-height:var(--floor);max-height:33%} section.override{height:auto;min-height:initial;max-height:unset}");
    const v = try sheet.compute(.{ .tag = "section" });
    try std.testing.expectEqual(@as(?Height, .{ .percent = 50 }), v.height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 24 }), v.min_height);
    try std.testing.expectEqual(@as(?Height, .{ .percent = 33 }), v.max_height);
    const w = try sheet.compute(.{ .tag = "section", .classes = &.{"override"} });
    try std.testing.expectEqual(@as(?Height, .auto), w.height);
    try std.testing.expectEqual(@as(?Height, .auto), w.min_height);
    try std.testing.expectEqual(@as(?Height, .none), w.max_height);
}

test "XML type and attribute names are case-sensitive without changing HTML" {
    const sheet = try parse("div{height:10px} DIV{height:20px} [data-k]{width:30px} [DATA-K]{width:40px}");
    const attributes: []const Attribute = &.{.{ .name = "data-k", .value = "x" }};
    const xml = try sheet.compute(.{ .tag = "div", .attributes = attributes, .xml_names = true });
    const html = try sheet.compute(.{ .tag = "div", .attributes = attributes });
    try std.testing.expectEqual(@as(?Height, .{ .px = 10 }), xml.height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 20 }), html.height);
    try std.testing.expectEqual(@as(?Width, .{ .px = 30 }), xml.width);
    try std.testing.expectEqual(@as(?Width, .{ .px = 40 }), html.width);
}

test "physical lengths compute actual dimensions, borders, signed margins and insets" {
    const sheet = try parse("div{width:2.54cm;min-width:25.4mm;max-width:1in;height:36PT;padding:1pc;border:12pt solid red;margin-left:-.5in;left:-.5in}");
    const used = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?Width, .{ .px = 96 }), used.width);
    try std.testing.expectEqual(@as(?Width, .{ .px = 96 }), used.min_width);
    try std.testing.expectEqual(@as(?Width, .{ .px = 96 }), used.max_width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 48 }), used.height);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 16 }), used.padding_top);
    try std.testing.expectEqual(@as(u32, 16), used.borders.?.edges[0].width);
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = -48 }), used.margin_left);
    try std.testing.expectEqual(@as(?Offset, .{ .length_percentage = .{ .px = -48, .percent = 0 } }), used.left);
    const custom = try parse("div{--distance:6pc;width:var(--distance)}");
    try std.testing.expectEqual(@as(?Width, .{ .px = 96 }), (try custom.compute(.{ .tag = "div" })).width);
    const fractional = try parse("div{width:1cm}");
    try std.testing.expectError(error.UnsupportedFractionalGeometry, fractional.compute(.{ .tag = "div" }));
    const too_large = try parse("div{width:1000in}");
    try std.testing.expectError(error.ComputedLengthLimit, too_large.compute(.{ .tag = "div" }));
}

test "font shorthand resets only represented font longhands and preserves priority per field" {
    const p = try parse("main{font:700 40px/2 Ahem,serif;color:red} p{line-height:4; font-weight:600!important;font:24px Noto Sans,sans-serif}");
    const main: Element = .{ .tag = "main" };
    const para: Element = .{ .tag = "p" };
    const parent = try p.computeResolved(main, &.{}, null, .{}, std.testing.allocator);
    const child = try p.computeResolved(para, &.{main}, null, parent, std.testing.allocator);
    try std.testing.expectEqual(@as(f64, 24), child.font_px);
    try std.testing.expectEqual(@as(?f64, 600), child.style.font_weight);
    try std.testing.expectEqual(LineHeight.Computed.normal, child.style.line_height.?);
    try std.testing.expectEqualStrings("Noto Sans", child.style.font_family.?.at(0).?.name);
    try std.testing.expectEqual(FontFamily.Generic.sans_serif, child.style.font_family.?.at(1).?.generic);
}

test "font shorthand checks all components before changing any inherited state" {
    const p = try parse("p{font:normal 700 24px/1.25 Ahem,serif; font:400 80px/3; font:10px/0.9 inherit; font:700 600 40px/2 serif}");
    const result = try p.computeResolved(.{ .tag = "p" }, &.{}, null, .{}, std.testing.allocator);
    try std.testing.expectEqual(@as(f64, 24), result.font_px);
    try std.testing.expectEqual(@as(?f64, 700), result.style.font_weight);
    try std.testing.expectEqualStrings("Ahem", result.style.font_family.?.at(0).?.name);
    try std.testing.expectEqual(@as(f64, 30), (try result.style.line_height.?.used(result.font_px)).px);
    for ([_][]const u8{ "italic 12px Ahem", "small-caps 12px serif", "condensed bold 12px Ahem", "menu", "var(--font)" }) |bad| {
        var empty: Declarations = .{};
        try std.testing.expectError(error.UnsupportedValue, putFontShorthand(&empty, bad, false));
    }
}

test "font shorthand CSS-wide resets and author rollback are per-longhand" {
    const p = try parse("main{font:700 24px/1.25 Ahem} p{font:400 30px/2 serif} .rollback{font:revert-layer}");
    const main: Element = .{ .tag = "main" };
    const parent = try p.computeResolved(main, &.{}, null, .{}, std.testing.allocator);
    const para: Element = .{ .tag = "p" };
    const initial = try p.computeResolved(para, &.{main}, "font:initial", parent, std.testing.allocator);
    try std.testing.expectEqual(font.initial_px, initial.font_px);
    try std.testing.expectEqual(@as(?f64, 400), initial.style.font_weight);
    try std.testing.expect(initial.style.font_family.?.isDefault());
    try std.testing.expectEqual(LineHeight.Computed.normal, initial.style.line_height.?);
    const prior = try p.computeResolved(para, &.{main}, "font:revert-layer", parent, std.testing.allocator);
    try std.testing.expectEqual(@as(f64, 30), prior.font_px);
    try std.testing.expectEqual(@as(?f64, 400), prior.style.font_weight);
    const reverted = try p.computeResolved(para, &.{main}, "font:revert", parent, std.testing.allocator);
    try std.testing.expectEqual(@as(f64, 24), reverted.font_px);
    try std.testing.expectEqual(@as(?f64, 700), reverted.style.font_weight);
    const layer = try p.computeResolved(.{ .tag = "p", .classes = &.{"rollback"} }, &.{main}, null, parent, std.testing.allocator);
    try std.testing.expectEqual(@as(f64, 24), layer.font_px);
    try std.testing.expectEqual(@as(?f64, 700), layer.style.font_weight);
}

test "font shorthand uses quote-aware boundaries and percent-leading context" {
    const p = try parse("p{font:normal /**/bold 150% / 125% \"A;hem!\", serif !/**/important; font-size:12px}");
    const value = try p.computeResolved(.{ .tag = "p" }, &.{}, "", .{}, std.testing.allocator);
    try std.testing.expectEqual(@as(f64, 24), value.font_px);
    try std.testing.expectEqualStrings("A;hem!", value.style.font_family.?.at(0).?.name);
    try std.testing.expectEqual(@as(f64, 30), (try value.style.line_height.?.used(value.font_px)).px);
}

test "word-wrap aliases overflow-wrap in one inherited cascade lane" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var sheet = try parse("section{overflow-wrap:anywhere} p{word-wrap:break-word;overflow-wrap:invalid} strong{WORD-WRAP:VAR(--wr);--wr:anywhere} div{overflow-wrap:normal!important;word-wrap:anywhere}");
    const parent = try sheet.computeResolved(.{ .tag = "section" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(OverflowWrap.anywhere, parent.style.overflow_wrap.?);
    const children = .{
        .{ "em", @as(?[]const u8, null), OverflowWrap.anywhere },
        .{ "p", @as(?[]const u8, null), OverflowWrap.break_word },
        .{ "p", @as(?[]const u8, "word-wrap:unset"), OverflowWrap.anywhere },
        .{ "p", @as(?[]const u8, "word-wrap:initial"), OverflowWrap.normal },
        .{ "p", @as(?[]const u8, "word-wrap:var(--missing)"), OverflowWrap.anywhere },
        .{ "strong", @as(?[]const u8, null), OverflowWrap.anywhere },
        .{ "div", @as(?[]const u8, null), OverflowWrap.normal },
    };
    inline for (children) |child| {
        const computed = try sheet.computeResolved(.{ .tag = child[0] }, &.{}, child[1], parent, a);
        try std.testing.expectEqual(child[2], computed.style.overflow_wrap.?);
    }
    try std.testing.expect(supportsDeclaration("word-wrap:BREAK-WORD"));
    try std.testing.expect(supportsDeclaration("word-wrap:var(--supported)"));
    try std.testing.expect(!supportsDeclaration("word-wrap:break-word anywhere"));
}

test "overflow shorthand and physical longhands retain priority and couple computed axes" {
    const program = try parse("div { overflow-x: clip !important; overflow: hidden; overflow-y: overlay; min-width:24px; width:20px; max-width:30px } div { min-width:auto; width:auto; max-width:none }");
    const base = try program.compute(.{ .tag = "div" });
    try std.testing.expectEqual(Overflow.clip, base.overflow_x.?);
    try std.testing.expectEqual(Overflow.auto, base.overflow_y.?);
    try std.testing.expect(base.width == null and base.min_width == null and base.max_width == null);
    const inherited = try program.computeWithParent(.{ .tag = "span" }, &.{}, "overflow:inherit", base);
    try std.testing.expectEqual(Overflow.clip, inherited.overflow_x.?);
    try std.testing.expectEqual(Overflow.auto, inherited.overflow_y.?);
    const unstated_axis = try program.computeWithContext(.{ .tag = "span" }, &.{}, "overflow-y:hidden");
    try std.testing.expectEqual(Overflow.auto, unstated_axis.overflow_x.?);
    const variable = try program.computeWithContext(.{ .tag = "span" }, &.{}, "--o:visible clip; overflow:var(--o)");
    try std.testing.expectEqual(Overflow.visible, variable.overflow_x.?);
    try std.testing.expectEqual(Overflow.clip, variable.overflow_y.?);
}

test "functional complex lists carry real parent and sibling scopes and correct specificity" {
    const wrapper: Element = .{ .tag = "main", .classes = &.{"wrap"} };
    const prior: Element = .{ .tag = "span", .classes = &.{"prev"} };
    const leaf: Element = .{ .tag = "p", .classes = &.{"target"}, .previous_element = &prior };
    const sheet = try parse(
        "p:is(.wrap > .prev + p, #unmatched) { width:15px } p.target{width:20px}" ++
            "p:where(.wrap > p) { min-width:4px } p { min-width:6px }" ++
            "p:not(.wrap > span, p + p){max-width:30px} p:not(.wrap > p){max-width:90px}",
    );
    const got = try sheet.computeWithContext(leaf, &.{wrapper}, null);
    try std.testing.expectEqual(Width{ .px = 15 }, got.width.?);
    try std.testing.expectEqual(Width{ .px = 6 }, got.min_width.?);
    try std.testing.expectEqual(Width{ .px = 30 }, got.max_width.?);
    const other = try sheet.computeWithContext(leaf, &.{.{ .tag = "main" }}, null);
    try std.testing.expectEqual(Width{ .px = 20 }, other.width.?);
    try std.testing.expectEqual(Width{ .px = 90 }, other.max_width.?);
}

test "filtered nth scans the element siblings in both directions and requires the subject to match" {
    var siblings: [5]Element = .{
        .{ .tag = "p", .classes = &.{"first"} },
        .{ .tag = "span", .classes = &.{"other"} },
        .{ .tag = "p", .classes = &.{"done"} },
        .{ .tag = "p", .classes = &.{"skip"} },
        .{ .tag = "p", .classes = &.{"done"} },
    };
    for (&siblings, 0..) |*item, index| {
        if (index > 0) item.previous_element = &siblings[index - 1];
        if (index + 1 < siblings.len) item.next_element = &siblings[index + 1];
    }
    const sheet = try parse(
        "p:nth-child(2 OF main > p.done, #never){width:10px} .done{width:20px}" ++
            "p:nth-last-child(-n + 1 of:is(.done, .first)){min-width:12px}" ++
            "p:nth-child(2 of p.done){max-width:80px}",
    );
    const parent = [_]Element{.{ .tag = "main" }};
    const last = try sheet.computeWithContext(siblings[4], &parent, null);
    try std.testing.expectEqual(Width{ .px = 10 }, last.width.?);
    try std.testing.expectEqual(Width{ .px = 12 }, last.min_width.?);
    try std.testing.expectEqual(Width{ .px = 80 }, last.max_width.?);
    const earlier = try sheet.computeWithContext(siblings[2], &parent, null);
    try std.testing.expectEqual(Width{ .px = 20 }, earlier.width.?);
    try std.testing.expectEqual(null, earlier.min_width);
    const skipped = try sheet.computeWithContext(siblings[3], &parent, null);
    try std.testing.expectEqual(null, skipped.width);
}

test "has follows scoped initial and chained relations without matching the anchor or leaking through the subtree" {
    var anchor: Element = .{ .tag = "article", .classes = &.{"hit"}, .relational_tree_complete = true };
    var empty: Element = .{ .tag = "span", .relational_tree_complete = true };
    var inner: Element = .{ .tag = "div", .relational_tree_complete = true };
    const grandchild: Element = .{ .tag = "b", .classes = &.{"match"}, .relational_tree_complete = true };
    var later: Element = .{ .tag = "section", .relational_tree_complete = true };
    const later_child: Element = .{ .tag = "em", .classes = &.{"later"}, .relational_tree_complete = true };
    anchor.first_element_child = &empty;
    empty.next_element = &inner;
    inner.previous_element = &empty;
    inner.first_element_child = &grandchild;
    anchor.next_element = &later;
    later.previous_element = &anchor;
    later.first_element_child = &later_child;
    const sheet = try parse(
        "article:has(> span + div > :is(article b.match), #x){width:20px}.hit{width:33px}" ++
            "article:has(.match){min-width:12px}" ++
            "article:has(+ section > em.later){max-width:44px}" ++
            "article:has(.hit, > b, .later){color:red}",
    );
    const got = try sheet.compute(anchor);
    try std.testing.expectEqual(Width{ .px = 20 }, got.width.?);
    try std.testing.expectEqual(Width{ .px = 12 }, got.min_width.?);
    try std.testing.expectEqual(Width{ .px = 44 }, got.max_width.?);
    try std.testing.expectEqual(null, got.color);
    try std.testing.expectError(error.UnsupportedSelector, (try parse("article:not(:has(*)){color:red}")).compute(.{ .tag = "article" }));
    for ([_][]const u8{ "a:has(b:has(c)){}", "a:has(:not(:has(c))){}", "a:has(.x::before){}", "a:has(>, p){}" }) |invalid|
        try std.testing.expectError(error.UnsupportedSelector, parse(invalid));
}

test "language, direction and empty derive from real markup state rather than style values" {
    const wrapper: Element = .{ .tag = "main", .attributes = &.{ .{ .name = "lang", .value = "de-Latn-DE" }, .{ .name = "dir", .value = "RTL" } } };
    const sheet = try parse("p:lang(fr,\"de-DE\"){width:15px} p:dir(rtl){min-width:5px} p:empty{max-width:20px}");
    var text: Element = .{ .tag = "p", .relational_tree_complete = true, .has_text_child = true };
    const inherited = try sheet.computeWithContext(text, &.{wrapper}, null);
    try std.testing.expectEqual(Width{ .px = 15 }, inherited.width.?);
    try std.testing.expectEqual(Width{ .px = 5 }, inherited.min_width.?);
    try std.testing.expectEqual(null, inherited.max_width);
    text.attributes = &.{ .{ .name = "lang", .value = "" }, .{ .name = "dir", .value = "auto" } };
    try std.testing.expectError(error.UnsupportedSelector, sheet.computeWithContext(text, &.{wrapper}, null));
    text.attributes = &.{.{ .name = "lang", .value = "" }};
    text.has_text_child = false;
    const empty = try sheet.computeWithContext(text, &.{wrapper}, null);
    try std.testing.expectEqual(null, empty.width);
    try std.testing.expectEqual(Width{ .px = 20 }, empty.max_width.?);
}

test "paint currentcolor uses inherited text color and rebinds an explicitly inherited background" {
    const sheet = try parse("div{color:red;background-color:rgb(from currentcolor r g b)} div div{color:green;background-color:inherit}");
    const a = std.testing.allocator;
    const outer = try sheet.computeResolved(.{ .tag = "div" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(try parseColor("red"), outer.style.background_color.?);
    const inner = try sheet.computeResolved(.{ .tag = "div" }, &.{.{ .tag = "div" }}, null, outer, a);
    try std.testing.expectEqual(try parseColor("green"), inner.style.background_color.?);
    try std.testing.expectEqual(try parseColor("green"), inner.style.color.?);
    try std.testing.expect(!supportsDeclaration("color:contrast-color(red blue)"));
    try std.testing.expect(supportsDeclaration("color:contrast-color(red)"));
}

test "compact ordinary declarations preserve ranking beyond legacy cap and retain the exact bound" {
    const prefix = comptime repeat("width:1px;", max_declarations);
    const more = "column-gap:1em;columns:2;column-width:30px;column-fill:auto;column-gap:normal!important;column-gap:4px;".*;
    const a = std.testing.allocator;
    const declarations = try parseCompactDeclarations(&(prefix ++ more), a);
    defer a.free(declarations.compact_custom);
    try std.testing.expectEqual(Columns.Gap.normal, declarations.style.column_gap.?);
    try std.testing.expectEqual(Columns.Count{ .integer = 2 }, declarations.style.column_count.?);
    try std.testing.expectEqual(Columns.Fill.auto, declarations.style.column_fill.?);
    try std.testing.expectError(error.DeclarationLimit, parseDeclarations(&(prefix ++ more)));
    try std.testing.expectError(error.UnsupportedProperty, parseCompactDeclarations(&(prefix ++ "unknown-property:1;".*), a));
}

test "columns shorthand resets omitted components and fragment line counts inherit" {
    const a = std.testing.allocator;
    var scratch = std.heap.ArenaAllocator.init(a);
    defer scratch.deinit();
    const sheet = try a.create(Program);
    defer a.destroy(sheet);
    try parseCompactInto(
        "div{font-size:20px;orphans:1;widows:3;column-width:10em;--col:2 4em;columns:var(--col)}" ++
            "p{columns:3;column-width:2em;columns:auto;orphans:initial}",
        .linked,
        sheet,
        scratch.allocator(),
    );
    const div: Element = .{ .tag = "div" };
    const parent = try sheet.computeResolvedWithScratch(div, &.{}, null, .{}, scratch.allocator(), a);
    try std.testing.expectEqual(Columns.Count{ .integer = 2 }, parent.style.column_count.?);
    try std.testing.expectEqual(Columns.Width{ .px = 80 }, parent.style.column_width.?);
    const child = try sheet.computeResolvedWithScratch(.{ .tag = "p" }, &.{div}, null, parent, scratch.allocator(), a);
    try std.testing.expect(!child.style.hasColumns());
    try std.testing.expectEqual(@as(u16, 2), child.style.orphans.?.count);
    try std.testing.expectEqual(@as(u16, 3), child.style.widows.?.count);
}

test "solid CSS background alpha remains distinct from opaque text and borders" {
    const fragment = try parse("div{color:green;background:rgb(255 0 0 / 50%)}");
    const computed = try fragment.compute(.{ .tag = "div" });
    try std.testing.expectEqual(Color{ .r = 255, .g = 0, .b = 0, .a = 128 }, computed.background_color.?);
    try std.testing.expectEqual(Color{ .r = 0, .g = 128, .b = 0 }, computed.color.?);
    try std.testing.expect(supportsDeclaration("background-color:rgb(0 0 0 / .5)"));
    try std.testing.expect(!supportsDeclaration("color:rgb(0 0 0 / .5)"));
}

test "invisible foreground preserves currentcolor channels without admitting partial paint" {
    const hidden = try parse("div{color:rgb(255 0 0 / 0);background-color:alpha(from currentcolor / 1);border-left:96px solid #1000}");
    const used = try hidden.compute(.{ .tag = "div" });
    try std.testing.expectEqual(Color{ .r = 255, .g = 0, .b = 0, .a = 0 }, used.color.?);
    try std.testing.expectEqual(Color{ .r = 255, .g = 0, .b = 0 }, used.background_color.?);
    try std.testing.expectEqual(BorderEdge{ .width = 96, .style = .solid, .color = .transparent }, used.borders.?.get(.left));
    try std.testing.expect(!supportsDeclaration("color:rgb(255 0 0 / .0001)"));
    try std.testing.expect(!supportsDeclaration("border-left-color:rgb(255 0 0 / .0001)"));
}

test "invalid literal sizes never displace an earlier cascade winner or claim feature support" {
    const sheet = try parse("p{width:70px;height:40px;min-width:20px;max-height:12px;padding:2px 4px}" ++
        "p{width:-1% !important;height:-1in;min-width:-2em;max-height:-3pt !important;" ++
        "padding:-8ex 22px!important;padding-right:-1rem}");
    const style = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(@as(?Width, .{ .px = 70 }), style.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 40 }), style.height);
    try std.testing.expectEqual(@as(?Width, .{ .px = 20 }), style.min_width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 12 }), style.max_height);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 2 }), style.padding_top);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 4 }), style.padding_right);
    try std.testing.expect(!supportsDeclaration("height:-1px"));
    try std.testing.expect(!supportsDeclaration("padding:1px -1ex"));
    try std.testing.expect(supportsDeclaration("height:var(--computed)"));
    try std.testing.expect(supportsDeclaration("padding:1px 0"));
    try std.testing.expectError(error.UnsupportedValue, parse("p{padding:-2invalid}"));
}

test "fractional preferred height stays exact through the cascade rather than becoming a rounded box" {
    const style = try (try parse("div{height:100pt;max-height:0}")).compute(.{ .tag = "div" });
    try std.testing.expect(style.height.? == .fractional_px);
    try std.testing.expectApproxEqAbs(@as(f64, 400.0 / 3.0), style.height.?.fractional_px, 1e-9);
    try std.testing.expectEqual(@as(?Height, .{ .px = 0 }), style.max_height);
}

test "zero distances need no runtime metric, while zero percentages keep their containing-block type" {
    const e: Element = .{ .tag = "div" };
    const style = try (try parse("div{width:0cqw;height:0EX;min-height:+0px;max-height:-0%}")).compute(e);
    try std.testing.expectEqual(@as(?Width, .{ .px = 0 }), style.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 0 }), style.height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 0 }), style.min_height);
    try std.testing.expectEqual(@as(?Height, .{ .percent = 0 }), style.max_height);
    const plus = try (try parse("div{height:+2%;max-width:5.0%}")).compute(e);
    try std.testing.expectEqual(@as(?Height, .{ .percent = 2 }), plus.height);
    try std.testing.expectEqual(@as(?Width, .{ .percent = 5 }), plus.max_width);
    try std.testing.expectError(error.UnsupportedValue, parse("div{height:2EX}"));
    try std.testing.expectError(error.UnsupportedValue, parse("div{height:0unknown}"));
    try std.testing.expectError(error.UnsupportedValue, parse("div{height:3.5%}"));
}

test "padding percentage longhands are resolved late and mixed shorthands retain reset and precedence" {
    const element: Element = .{ .tag = "main" };
    const sheet = try parse("main{padding:12.5% 3px 0 10%;padding-right:2.5%;padding:-3% 40px!important}");
    const computed = try sheet.compute(element);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .percent = 12.5 }), computed.padding_top);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .percent = 2.5 }), computed.padding_right);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 0 }), computed.padding_bottom);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .percent = 10 }), computed.padding_left);
}

test "selector comments preserve token boundaries and Unicode names" {
    const sheet = try parse("main /* ignored */ > /* ignored */ [|role]./**/壹#写 /* ignored */ {color:green}");
    const node: Element = .{ .tag = "p", .classes = &.{"壹"}, .id = "写", .attributes = &.{.{ .name = "role", .value = "none" }} };
    const computed = try sheet.computeWithContext(node, &.{.{ .tag = "main" }}, null);
    try std.testing.expect(computed.color != null);
    try std.testing.expectError(error.UnsupportedSelector, parse("p/**/main{color:red}"));
    try std.testing.expectError(error.UnsupportedSelector, parse("#/**/foo{color:red}"));
    try std.testing.expectError(error.UnsupportedSelector, parse("[ns|role]{color:red}"));
    try std.testing.expectError(error.UnsupportedSelector, parse(".\u{00a0}{color:red}"));
}

test "style-list recovery never treats unimplemented selectors as malformed" {
    for ([_][]const u8{
        "body,, div",        "#1name, body", "div. span",                 "[1digit], div", "[data-x~=], div",
        ":dir(ltr, rtl), p", ":lang(0), p",  "p:first-line > p, #target", "[| x], p",
    }) |v| try std.testing.expect(definitelyMalformedSelectorList(v));
    for ([_][]const u8{
        "body, div:hover",
        ".壹, p",
        "p:first-line, p",
        ":dir(rtl), p",
        ":lang(\"0\"), p",
        ":is([data-x='a,,.'], .fallback), p",
        ":has(> div)~*",
        "[ns|role], body",
        ".\\31 name, body",
        ".\u{00a0}name",
        "./**/foo",
    }) |v| try std.testing.expect(!definitelyMalformedSelectorList(v));
}

test "bounded forgiving selectors discard only proven invalid arms and preserve specificity" {
    const sheet = try parse("div:is(.hit, #never::before, .0, ) {width:11px}" ++
        "div.hit {width:22px} div:where(.hit, ::after) {height:13px} div {height:29px}" ++
        "div:is(::before, , > b) {max-width:7px}");
    const value = try sheet.compute(.{ .tag = "div", .classes = &.{"hit"} });
    try std.testing.expectEqual(@as(?Width, .{ .px = 22 }), value.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 29 }), value.height);
    try std.testing.expectEqual(@as(?Width, null), value.max_width);
    try std.testing.expectError(error.UnsupportedSelector, parse(":is(.hit, :hover) {width:1px}"));
    try std.testing.expectError(error.UnsupportedSelector, parse("div:not(.hit, ::before) {width:1px}"));
}

test "webkit match-parent computes from parent direction and retains absolute inherited values" {
    const program = try parse("p{text-align:-webkit-match-parent}html{text-align:-webkit-match-parent}");
    const explicit_ltr: Element = .{ .tag = "section", .attributes = &.{.{ .name = "dir", .value = "ltr" }} };
    const explicit_rtl: Element = .{ .tag = "section", .attributes = &.{.{ .name = "dir", .value = "rtl" }} };
    const automatic: Element = .{ .tag = "section", .attributes = &.{.{ .name = "dir", .value = "auto" }} };
    const rtl_child: Element = .{ .tag = "p", .attributes = explicit_rtl.attributes };
    const ltr_child: Element = .{ .tag = "p", .attributes = explicit_ltr.attributes };
    try std.testing.expectEqual(TextAlign.left, (try program.computeWithParent(rtl_child, &.{explicit_ltr}, null, .{ .text_align = .start })).text_align.?);
    try std.testing.expectEqual(TextAlign.right, (try program.computeWithParent(ltr_child, &.{explicit_rtl}, null, .{ .text_align = .start })).text_align.?);
    try std.testing.expectEqual(TextAlign.right, (try program.computeWithParent(rtl_child, &.{explicit_ltr}, null, .{ .text_align = .end })).text_align.?);
    try std.testing.expectEqual(TextAlign.left, (try program.computeWithParent(ltr_child, &.{explicit_rtl}, null, .{ .text_align = .end })).text_align.?);
    for ([_]TextAlign{ .left, .right, .center }) |value|
        try std.testing.expectEqual(value, (try program.computeWithParent(ltr_child, &.{automatic}, null, .{ .text_align = value })).text_align.?);
    try std.testing.expectError(error.UncertifiedComputedValue, program.computeWithParent(ltr_child, &.{automatic}, null, .{ .text_align = .start }));
    try std.testing.expectEqual(TextAlign.start, (try program.compute(.{ .tag = "html", .root = true, .attributes = explicit_rtl.attributes })).text_align.?);
    try std.testing.expect(supportsDeclaration("text-align:-webkit-match-parent"));
    try std.testing.expect(!supportsDeclaration("text-align:match-parent"));
}

test "appearance spellings share a cascade slot for order importance and resolved variables" {
    const elem: Element = .{ .tag = "button" };
    const rows = [_]struct { css: []const u8, expected: Appearance }{
        .{ .css = "appearance:none; -webkit-appearance:button", .expected = .button },
        .{ .css = "-webkit-appearance:button; appearance:none", .expected = .none },
        .{ .css = "appearance:none!important; -webkit-appearance:button", .expected = .none },
        .{ .css = "appearance:none; -webkit-appearance:button!important", .expected = .button },
        .{ .css = "-webkit-appearance:button!important; appearance:none!important", .expected = .none },
        .{ .css = "appearance:none; -webkit-appearance:var(--a,button)", .expected = .button },
        .{ .css = "appearance:button; -webkit-appearance:var(--missing)", .expected = .none },
        .{ .css = "appearance:button; -webkit-appearance:initial", .expected = .none },
        .{ .css = "-WEBKIT-APPEARANCE:auto", .expected = .auto },
    };
    var source: [256]u8 = undefined;
    for (rows) |row| {
        const raw = try std.fmt.bufPrint(&source, "button{{{s}}}", .{row.css});
        const sheet = try parse(raw);
        const style = try sheet.compute(elem);
        try std.testing.expectEqual(@as(?Appearance, row.expected), style.appearance);
    }
    try std.testing.expectError(error.UnsupportedValue, parse("button{appearance:textfield}"));
    try std.testing.expectError(error.UnsupportedValue, parse("button{appearance:inherit}"));
}

test "deferred padding shorthand is cascaded before rem/px expansion and longhand overrides" {
    const element: Element = .{ .tag = "main" };
    const program = try parse("main{--p:6px 12px;padding:var(--p);padding-right:7px!important}");
    const style = try program.compute(element);
    try std.testing.expectEqual(PaddingLength{ .px = 6 }, style.padding_top.?);
    try std.testing.expectEqual(PaddingLength{ .px = 7 }, style.padding_right.?);
    try std.testing.expectEqual(PaddingLength{ .px = 6 }, style.padding_bottom.?);
    try std.testing.expectEqual(PaddingLength{ .px = 12 }, style.padding_left.?);
}

test "transparent background reset participates in normal and important author order" {
    const sheet = try parse("div{background-color:red;background-clip:padding-box;background:0 0}span{background-color:red!important;background:0 0}");
    const div = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?Color, .{ .r = 0, .g = 0, .b = 0, .a = 0 }), div.background_color);
    try std.testing.expectEqual(@as(?BackgroundClip, .border_box), div.background_clip);
    try std.testing.expectEqual(@as(?Color, .{ .r = 255, .g = 0, .b = 0 }), (try sheet.compute(.{ .tag = "span" })).background_color);
    try std.testing.expectError(error.UnsupportedValue, parse("div{background:0 0 0}"));
}

test "none is the only proven filter value, even after variable substitution" {
    const sheet = try parse("div{filter:var(--missing)}p{--v:none;filter:var(--v)}span{--v:opacity(1);filter:var(--v)}");
    try std.testing.expectEqual(@as(?Filter, null), (try sheet.compute(.{ .tag = "div" })).filter);
    try std.testing.expectEqual(@as(?Filter, .none), (try sheet.compute(.{ .tag = "p" })).filter);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.compute(.{ .tag = "span" }));
    try std.testing.expectError(error.UnsupportedValue, parse("div{filter:brightness(1)}"));
}

test "decoration ink has independent alpha and shorthand priority, and no Chromium vendor alias" {
    const sheet = try parse("p{text-decoration:underline;--ink:0,0,255;text-decoration-color:rgba(var(--ink),.5);-webkit-text-decoration-color:green!important}" ++
        "div{text-decoration-color:blue;text-decoration:underline}" ++
        "span{text-decoration-color:red!important;text-decoration:underline}");
    const p = try sheet.compute(.{ .tag = "p" });
    try std.testing.expectEqual(@as(?TextDecorationColor, .{ .rgba = .{ .r = 0, .g = 0, .b = 255, .a = 128 } }), p.text_decoration_color);
    try std.testing.expectEqual(@as(?TextDecorationLine, .underline), p.text_decoration_line);
    try std.testing.expectEqual(@as(?TextDecorationColor, null), (try sheet.compute(.{ .tag = "div" })).text_decoration_color);
    try std.testing.expectEqual(@as(?TextDecorationColor, .{ .rgba = .{ .r = 255, .g = 0, .b = 0 } }), (try sheet.compute(.{ .tag = "span" })).text_decoration_color);
    try std.testing.expect(!supportsDeclaration("-webkit-text-decoration-color:blue"));
}

test "focus selectors retain exact specificity and require an observed state" {
    var program = try parse("span.target:not(:focus):not(:focus-within){width:1px;clip:rect(0,0,0,0)} span.target{width:12px}");
    const target: Element = .{ .tag = "span", .classes = &.{"target"}, .focus = false, .focus_within = false };
    const unfocused = try program.compute(target);
    try std.testing.expectEqual(Width{ .px = 1 }, unfocused.width.?);
    try std.testing.expectEqual(Clip.empty_rect, unfocused.clip.?);
    var focused = target;
    focused.focus = true;
    focused.focus_within = true;
    try std.testing.expectEqual(Width{ .px = 12 }, (try program.compute(focused)).width.?);
    var unknown = target;
    unknown.focus_within = null;
    try std.testing.expectError(error.UnsupportedSelector, program.compute(unknown));
}

test "last line alignment inherits, resets, and retains earlier values after invalid direct syntax" {
    const sheet = try parse("main{text-align-last:right} div{--align:center;text-align-last:var(--align)} p{text-align-last:end;text-align-last:bogus} aside{text-align-last:initial}");
    const main: Element = .{ .tag = "main" };
    var storage: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer storage.deinit();
    const alloc = storage.allocator();
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, alloc);
    try std.testing.expectEqual(TextAlignLast.right, parent.style.text_align_last.?);
    const child = try sheet.computeResolved(.{ .tag = "span" }, &.{main}, null, parent, alloc);
    try std.testing.expectEqual(TextAlignLast.right, child.style.text_align_last.?);
    for ([_]struct { []const u8, TextAlignLast }{ .{ "div", .center }, .{ "p", .end }, .{ "aside", .auto } }) |row| {
        const value = try sheet.computeResolved(.{ .tag = row[0] }, &.{main}, null, parent, alloc);
        try std.testing.expectEqual(row[1], value.style.text_align_last.?);
    }
    try std.testing.expect(supportsDeclaration("text-align-last:justify"));
    try std.testing.expect(!supportsDeclaration("text-align-last:sideways"));
}

test "bounded captured aggregate retains the same winner beyond the legacy array" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const sample = comptime repeat("p{width:1px}", 174) ++ "p#chosen{width:24px}p{width:36px}";
    const program = try arena.allocator().create(Program);
    try std.testing.expectError(error.RuleLimit, parseInto(sample, .linked, program));
    try parseCertifiedCaptureInto(sample, program, arena.allocator(), null);
    try std.testing.expectEqual(@as(usize, 176), program.count);
    try std.testing.expectEqual(Width{ .px = 24 }, (try program.computeResolved(.{ .tag = "p", .id = "chosen" }, &.{}, null, .{}, arena.allocator())).style.width.?);
    try std.testing.expectEqual(Width{ .px = 36 }, (try program.computeResolved(.{ .tag = "p" }, &.{}, null, .{}, arena.allocator())).style.width.?);
    try std.testing.expectError(error.RuleLimit, parseCertifiedCaptureInto(&(comptime repeat("p{width:1px}", max_captured_rules + 1)), program, arena.allocator(), null));
}

test "direction inherits HTML hints unless CSS direction explicitly wins, and all does not reset it" {
    const attrs = [_]Attribute{.{ .name = "dir", .value = "RTL" }};
    const child_attrs = [_]Attribute{.{ .name = "dir", .value = "ltr" }};
    const main: Element = .{ .tag = "main", .attributes = &attrs };
    const sheet = try parse("em{direction:inherit} strong{direction:ltr} span{direction:ltr;all:inherit}");
    var storage: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer storage.deinit();
    const alloc = storage.allocator();
    const parent = try sheet.computeResolved(main, &.{}, null, .{}, alloc);
    try std.testing.expectEqual(Direction.rtl, parent.style.direction.?);
    for ([_]struct { []const u8, []const Attribute, Direction }{
        .{ "p", &.{}, .rtl },
        .{ "p", &child_attrs, .ltr },
        .{ "em", &child_attrs, .rtl },
        .{ "strong", &attrs, .ltr },
        .{ "span", &attrs, .ltr },
    }) |row| {
        const child = try sheet.computeResolved(.{ .tag = row[0], .attributes = row[1] }, &.{main}, null, parent, alloc);
        try std.testing.expectEqual(row[2], child.style.direction.?);
    }
}

test "WebKit box-sizing alias uses the canonical cascade slot without registering other prefixes" {
    const element: Element = .{ .tag = "div" };
    const rows = [_]struct { css: []const u8, expected: BoxSizing }{
        .{ .css = "box-sizing:content-box;-webkit-box-sizing:border-box", .expected = .border_box },
        .{ .css = "-webkit-box-sizing:border-box;box-sizing:content-box", .expected = .content_box },
        .{ .css = "box-sizing:content-box!important;-webkit-box-sizing:border-box", .expected = .content_box },
        .{ .css = "box-sizing:content-box;-webkit-box-sizing:border-box!important", .expected = .border_box },
        .{ .css = "-webkit-box-sizing:border-box!important;box-sizing:content-box!important", .expected = .content_box },
        .{ .css = "--mode:border-box;-WEBKIT-BOX-SIZING:var(--mode)", .expected = .border_box },
        .{ .css = "box-sizing:border-box;-webkit-box-sizing:var(--missing)", .expected = .content_box },
        .{ .css = "box-sizing:border-box;-webkit-box-sizing:initial", .expected = .content_box },
        .{ .css = "box-sizing:border-box;-webkit-box-sizing:unset", .expected = .content_box },
    };
    for (rows) |row| {
        var buffer: [128]u8 = undefined;
        const css = try std.fmt.bufPrint(&buffer, "div{{{s}}}", .{row.css});
        const computed = try (try parse(css)).compute(element);
        try std.testing.expectEqual(@as(?BoxSizing, row.expected), computed.box_sizing);
    }
    try std.testing.expect(supportsDeclaration("-webkit-box-sizing:border-box"));
    try std.testing.expect(!supportsDeclaration("-moz-box-sizing:border-box"));
    try std.testing.expect(!supportsDeclaration("-webkit-box-sizing:padding-box"));
}

test "substituted spacing calc keeps dimensions and resets an invalid winning declaration" {
    const el: Element = .{ .tag = "main" };
    const out = try (try parse("main{--g:1.5rem;--zero:0;padding:calc(var(--g)*.5) calc(var(--g) - 4px);padding-right:3px!important;margin-top:13px;margin-top:calc(-1 * var(--zero));margin-left:calc(-.5 * var(--g))}")).compute(el);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 12 }), out.padding_top);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 3 }), out.padding_right);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .px = 20 }), out.padding_left);
    try std.testing.expectEqual(@as(?MarginLength, null), out.margin_top);
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = -12 }), out.margin_left);
}

test "spacing calc does not guess unresolved mixed or fractional geometry" {
    const el: Element = .{ .tag = "main" };
    const clamped = try (try parse("main{--g:20%;padding-left:calc(-1 * var(--g));margin-right:calc(.5 * var(--g))}")).compute(el);
    try std.testing.expectEqual(@as(?PaddingLength, .{ .percent = 0 }), clamped.padding_left);
    try std.testing.expectEqual(@as(?MarginLength, .{ .percent = 10 }), clamped.margin_right);
    try std.testing.expectError(error.UncertifiedComputedValue, (try parse("main{--g:20%;padding-left:calc(1px + var(--g))}")).compute(el));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, (try parse("main{--g:3px;padding-left:calc(.5 * var(--g))}")).compute(el));
}

test "certified linked selector lists keep later branches and specificity" {
    const declarations = "a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q,r,s,t,u,v,w,x,y,z,aa,bb,cc,dd,ee,#target{width:19px} .other{width:20px}";
    try std.testing.expectError(error.SelectorLimit, parse(declarations));
    const a = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const program = try a.create(Program);
    defer a.destroy(program);
    try std.testing.expectError(error.SelectorLimit, parseCompactInto(declarations, .linked, program, arena.allocator()));
    for ([_]bool{ false, true }) |aggregate| {
        if (aggregate) try parseCertifiedCaptureInto(declarations, program, arena.allocator(), null) else try parseCompactInto(declarations, .certified_linked, program, arena.allocator());
        const specific = (try program.computeResolved(.{ .tag = "div", .id = "target", .classes = &.{"other"} }, &.{}, null, .{}, arena.allocator())).style;
        try std.testing.expectEqual(Width{ .px = 19 }, specific.width.?);
        const no_id = (try program.computeResolved(.{ .tag = "aa", .classes = &.{"other"} }, &.{}, null, .{}, arena.allocator())).style;
        try std.testing.expectEqual(Width{ .px = 20 }, no_id.width.?);
    }
    try std.testing.expectError(error.SelectorLimit, parseCertifiedCaptureInto(
        "a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q,r,s,t,u,v,w,x,y,z,aa,bb,cc,dd,ee,ff,gg{width:12px}",
        program,
        arena.allocator(),
        null,
    ));
    try std.testing.expectError(error.UnsupportedSelector, parseCertifiedCaptureInto(
        "a,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q,div:still-unknown{width:12px}",
        program,
        arena.allocator(),
        null,
    ));
}

test "exact captures extend only the compact ordinary declaration budget" {
    const source = "div{" ++ repeat("width:1px;", 31) ++ "width:23px!important}";
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const program = try arena.allocator().create(Program);
    try std.testing.expectError(error.DeclarationLimit, parseCompactInto(source, .linked, program, arena.allocator()));
    try parseCompactInto(source, .certified_linked, program, arena.allocator());
    const computed = (try program.computeResolved(.{ .tag = "div" }, &.{}, null, .{}, arena.allocator())).style;
    try std.testing.expectEqual(Width{ .px = 23 }, computed.width.?);
    try std.testing.expectError(error.DeclarationLimit, parseCertifiedCaptureInto("div{" ++ repeat("width:1px;", 33) ++ "}", program, arena.allocator(), null));
    try std.testing.expectError(error.UnsupportedProperty, parseCertifiedCaptureInto("div{" ++ repeat("width:1px;", 17) ++ "unknown-property:1px;}", program, arena.allocator(), null));
}

test "one-value text overflow participates in priority reset and explicit inheritance" {
    const program = try parse("select{text-overflow:ellipsis!important;text-overflow:clip} p{text-overflow:initial} span{text-overflow:inherit} b{text-overflow:var(--overflow);--overflow:ellipsis}");
    try std.testing.expectEqual(TextOverflow.ellipsis, (try program.compute(.{ .tag = "select" })).text_overflow.?);
    try std.testing.expectEqual(TextOverflow.clip, (try program.compute(.{ .tag = "p" })).text_overflow.?);
    try std.testing.expectEqual(TextOverflow.ellipsis, (try program.computeWithParent(.{ .tag = "span" }, &.{}, null, .{ .text_overflow = .ellipsis })).text_overflow.?);
    try std.testing.expectEqual(null, (try program.computeWithParent(.{ .tag = "i" }, &.{}, null, .{ .text_overflow = .ellipsis })).text_overflow);
    try std.testing.expectEqual(TextOverflow.ellipsis, (try program.compute(.{ .tag = "b" })).text_overflow.?);
    try std.testing.expectError(error.UnsupportedValue, parse("p{text-overflow:clip ellipsis}"));
}

test "direct spacing math uses element and root bases without losing priority" {
    const sty = try (try parse("select{font-size:20px;padding:8px calc(1.5em + 16px) 6px calc(25% - 5%);padding-left:3px!important;margin-top:calc(-.5em + 3px)}")).compute(.{ .tag = "select" });
    try std.testing.expectEqual(PaddingLength{ .px = 46 }, sty.padding_right.?);
    try std.testing.expectEqual(PaddingLength{ .px = 8 }, sty.padding_top.?);
    try std.testing.expectEqual(PaddingLength{ .px = 3 }, sty.padding_left.?);
    try std.testing.expectEqual(MarginLength{ .px = -7 }, sty.margin_top.?);
    try std.testing.expectError(error.UnsupportedValue, parse("select{padding-right:calc(-1 * 0)}"));
    try std.testing.expectError(error.UncertifiedComputedValue, (try parse("select{padding-right:calc(10% + 1px)}")).compute(.{ .tag = "select" }));
}

test "legacy MS select glyph is malformed only in stock reference profile" {
    const profile: SelectorParseProfile = .chromium_158_linux_headless_stock;
    try std.testing.expect(definitelyMalformedSelectorListFor("select::-ms-expand", profile));
    try std.testing.expect(definitelyMalformedSelectorListFor("main,select::-MS-EXPAND", profile));
    try std.testing.expect(!definitelyMalformedSelectorListFor("select::-ms-expand", .portable));
    for ([_][]const u8{
        "select::-ms-expandish",
        "select::-ms-expand()",
        "[data-label='::-ms-expand']",
        "select:is(select,::-ms-expand)",
    }) |raw| try std.testing.expect(!definitelyMalformedSelectorListFor(raw, profile));
}

test "box size calc resolves viewport lengths without inventing a containing-block basis" {
    var sheet = try parse("div{--nav:54px;font-size:20px;width:calc(2em + 8px);height:calc(100vh - var(--nav));min-width:calc(2rem + 16px);max-height:calc(2em - 70px)}");
    const el: Element = .{ .tag = "div" };
    try std.testing.expectError(error.MissingFontViewport, sheet.compute(el));
    sheet.font_viewport = .{ .width = 390, .height = 800 };
    const actual = try sheet.compute(el);
    try std.testing.expectEqual(Width{ .px = 48 }, actual.width.?);
    try std.testing.expectEqual(Height{ .px = 746 }, actual.height.?);
    try std.testing.expectEqual(Width{ .px = 56 }, actual.min_width.?);
    try std.testing.expectEqual(Height{ .px = 0 }, actual.max_height.?);
    try std.testing.expectError(error.UncertifiedComputedValue, (try parse("div{width:calc(100% - 32px)}")).compute(el));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, (try parse("div{width:calc(33% / 2)}")).compute(el));
}

test "history-free selector state stays inside explicit capture profile and nested cascade" {
    const source = "a{width:10px}a:where(:visited,.live){width:16px}a:visited{width:99px}a:not(:visited){height:3px}a:any-link{padding-left:7px}";
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p = try a.create(Program);
    try std.testing.expectError(error.UnsupportedSelector, parseInto(source, .certified_linked, p));
    try parseCertifiedCaptureFor(source, p, a, null, .history_free_certified_linked);
    try std.testing.expectEqual(@as(usize, 5), p.count); // no stripping
    const live = (try p.computeResolved(.{ .tag = "a", .classes = &.{"live"}, .history_free_hyperlink = true }, &.{}, null, .{}, a)).style;
    try std.testing.expectEqual(Width{ .px = 16 }, live.width.?);
    try std.testing.expectEqual(Height{ .px = 3 }, live.height.?);
    try std.testing.expectEqual(PaddingLength{ .px = 7 }, live.padding_left.?);
    const nonlink = (try p.computeResolved(.{ .tag = "a", .history_free_hyperlink = false }, &.{}, null, .{}, a)).style;
    try std.testing.expectEqual(Width{ .px = 10 }, nonlink.width.?);
    try std.testing.expectEqual(Height{ .px = 3 }, nonlink.height.?);
    try std.testing.expect(nonlink.padding_left == null);
    try std.testing.expectError(error.UnsupportedSelector, p.computeResolved(.{ .tag = "a" }, &.{}, null, .{}, a));
}

test "list style routes type and position independently through shorthand and inheritance" {
    const p = try parse("ul{--flags:disc inside;list-style:var(--flags);list-style-type:none!important}li{list-style-position:unset}");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const ul = try p.computeResolved(.{ .tag = "ul" }, &.{}, null, .{}, arena.allocator());
    try std.testing.expectEqual(ListStyle.none, ul.style.list_style.?);
    try std.testing.expectEqual(ListStylePosition.inside, ul.style.list_style_position.?);
    const li = try p.computeResolved(.{ .tag = "li" }, &.{.{ .tag = "ul" }}, null, ul, arena.allocator());
    try std.testing.expectEqual(ListStyle.none, li.style.list_style.?);
    try std.testing.expectEqual(ListStylePosition.inside, li.style.list_style_position.?);
    const reset = try (try parse("ul{list-style-position:inside;list-style:disc none}")).compute(.{ .tag = "ul" });
    try std.testing.expectEqual(ListStyle.disc, reset.list_style.?);
    try std.testing.expectEqual(ListStylePosition.outside, reset.list_style_position.?);
    try std.testing.expectError(error.UnsupportedValue, parse("ul{list-style:disc inside outside}"));
    try std.testing.expectError(error.UnsupportedValue, parse("ul{list-style:url(example.svg)}"));
}

test "circle marker type accepts genuine shorthand and later reset" {
    const sheet = try parse("ul{list-style:none circle inside}ol{list-style:circle outside;list-style-type:none}");
    const visible = try sheet.compute(.{ .tag = "ul" });
    try std.testing.expectEqual(ListStyle.circle, visible.list_style.?);
    try std.testing.expectEqual(ListStylePosition.inside, visible.list_style_position.?);
    const reset = try sheet.compute(.{ .tag = "ol" });
    try std.testing.expectEqual(ListStyle.none, reset.list_style.?);
    try std.testing.expectEqual(ListStylePosition.outside, reset.list_style_position.?);
}

test "text wrap balance uses valid modes, priority, and inherited longhand" {
    const p = try parse("section{text-wrap:wrap balance}h1{text-wrap:balance!important;text-wrap:wrap}div{text-wrap:wrap}");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parent = try p.computeResolved(.{ .tag = "section" }, &.{}, null, .{}, a);
    const child = try p.computeResolved(.{ .tag = "p" }, &.{.{ .tag = "section" }}, null, parent, a);
    try std.testing.expectEqual(TextWrapStyle.balance, parent.style.text_wrap_style.?);
    try std.testing.expectEqual(TextWrapStyle.balance, child.style.text_wrap_style.?);
    try std.testing.expectEqual(TextWrapStyle.balance, (try p.compute(.{ .tag = "h1" })).text_wrap_style.?);
    try std.testing.expectEqual(TextWrapStyle.auto, (try p.compute(.{ .tag = "div" })).text_wrap_style.?);
    const no_wrap = try (try parse("p{text-wrap:nowrap balance}")).compute(.{ .tag = "p" });
    try std.testing.expectEqual(TextWrapMode.nowrap, no_wrap.text_wrap_mode.?);
    try std.testing.expectEqual(TextWrapStyle.balance, no_wrap.text_wrap_style.?);
    try std.testing.expectError(error.UnsupportedValue, parse("p{text-wrap:wrap nowrap}"));
    try std.testing.expectError(error.UnsupportedValue, parse("p{text-wrap:pretty}"));
}

test "optional ligature state inherits and font shorthand restores normal" {
    const p = try parse("main{--mode:none;font-variant-ligatures:var(--mode)}.reset{font:40px/48px serif}");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const main = try p.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a);
    const child = try p.computeResolved(.{ .tag = "p" }, &.{.{ .tag = "main" }}, null, main, a);
    const reset = try p.computeResolved(.{ .tag = "p", .classes = &.{"reset"} }, &.{.{ .tag = "main" }}, null, main, a);
    try std.testing.expectEqual(FontLigatures.none, main.style.font_variant_ligatures.?);
    try std.testing.expectEqual(FontLigatures.none, child.style.font_variant_ligatures.?);
    try std.testing.expectEqual(FontLigatures.normal, reset.style.font_variant_ligatures.?);
    try std.testing.expectError(error.UnsupportedValue, parse("p{font-variant-ligatures:no-common-ligatures contextual}"));
}

test "static cursor stays a typed inherited cascade value without accepting images" {
    const p = try parse("div{cursor:alias!important;cursor:<value>!important}p.kind{cursor:nwse-resize}p.reset{cursor:initial}p.rollback{cursor:revert}");
    const div = try p.compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?CursorKeyword, .alias), div.cursor);
    const inherited = try p.computeWithParent(.{ .tag = "p" }, &.{}, null, div);
    try std.testing.expectEqual(@as(?CursorKeyword, .alias), inherited.cursor);
    const kind = try p.computeWithParent(.{ .tag = "p", .classes = &.{"kind"} }, &.{}, "cursor: VeRTiCaL-TeXt", div);
    try std.testing.expectEqual(@as(?CursorKeyword, .vertical_text), kind.cursor);
    const reset = try p.computeWithParent(.{ .tag = "p", .classes = &.{"reset"} }, &.{}, null, div);
    try std.testing.expectEqual(@as(?CursorKeyword, .auto), reset.cursor);
    const rollback = try p.computeWithParent(.{ .tag = "p", .classes = &.{"rollback"} }, &.{}, null, div);
    try std.testing.expectEqual(@as(?CursorKeyword, .alias), rollback.cursor);
    try std.testing.expectError(error.UnsupportedValue, parse("div{cursor:url(/cursor.cur), auto}"));
}

test "ch margins measure the used font and inherit computed px64, not the child basis" {
    var p = try parse("main{font-size:16px;font-weight:600;margin-left:.5ch}p{font-size:20px;margin-left:inherit}");
    const Oracle = struct {
        fn zero(_: *const anyopaque, _: ?FontFamily.Computed, size: f64, weight: f64) ?u32 {
            return if (size == 16 and weight == 600) 704 else null;
        }
    };
    const opaque_ctx: u8 = 0;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.UncertifiedComputedValue, p.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a));
    p.font_zero = .{ .ctx = &opaque_ctx, .advance_64 = Oracle.zero };
    const main = try p.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(MarginLength{ .px64 = 352 }, main.style.margin_left.?);
    const child = try p.computeResolved(.{ .tag = "p" }, &.{.{ .tag = "main" }}, null, main, a);
    try std.testing.expectEqual(MarginLength{ .px64 = 352 }, child.style.margin_left.?);
}

test "archive class metadata retains late class and long attribute matching without loosening defaults" {
    const program = try parse(".last[data-archive^='proof'] { display: none }");
    const long_class = repeat("x", 110);
    const long_value = "proof" ++ repeat("x", 2470);
    const classes = [_][]const u8{&long_class} ++ (@as([16][]const u8, @splat("ordinary"))) ++ .{"last"};
    const attributes = [_]Attribute{.{ .name = "data-archive", .value = long_value }};
    var element: Element = .{ .tag = "div", .classes = &classes, .attributes = &attributes };
    try std.testing.expectError(error.ElementLimit, element.validate());
    element.archive_attribute_budget = true;
    try std.testing.expectEqual(Display.none, (try program.compute(element)).display.?);
    try std.testing.expectError(error.SelectorLimit, parse("." ++ long_class ++ " {display:none}"));
    element.classes = &.{&repeat("x", max_archive_class_bytes + 1)};
    try std.testing.expectError(error.ElementLimit, element.validate());
    element.classes = &.{};
    element.attributes = &.{.{ .name = "data-archive", .value = &repeat("x", max_archive_attribute_value + 1) }};
    try std.testing.expectError(error.ElementLimit, element.validate());
}

test "certified archive escapes match decoded class atoms without changing specificity" {
    const source = ".score{color:red}.top-1\\/2,.missing\\,entry{color:blue}.score.top-1\\/2{color:green}";
    try std.testing.expectError(error.UnsupportedSelector, parse(source));
    var program: Program = undefined;
    try parseInto(source, .archive_certified_linked, &program);
    try std.testing.expectEqual(try parseColor("green"), (try program.compute(.{ .tag = "p", .classes = &.{ "top-1/2", "score" } })).color.?);
    try std.testing.expectEqual(try parseColor("blue"), (try program.compute(.{ .tag = "p", .classes = &.{"missing,entry"} })).color.?);
    try std.testing.expectEqual(try parseColor("red"), (try program.compute(.{ .tag = "p", .classes = &.{ "top-1", "score" } })).color.?);
    var decoded: [max_archive_class_bytes]u8 = undefined;
    try std.testing.expectEqualStrings("25%", singleArchiveEscapedClass(".\\32 5\\%", &decoded).?);
    try std.testing.expect(singleArchiveEscapedClass(".a\\,b, .c", &decoded) == null);
    try std.testing.expect(singleArchiveEscapedClass(".a\\/b:hover", &decoded) == null);
    try std.testing.expectError(error.UnsupportedSelector, parseInto("[name=escaped\\/value]{color:red}", .archive_certified_linked, &program));
}

test "authenticated inline declaration budget preserves every authored winner" {
    const source = "position:fixed;top:1px;left:1px;width:1px;height:0;padding:0;margin:-1px;overflow:hidden;clip:rect(0, 0, 0, 0);white-space:nowrap;border-width:0;display:none";
    try std.testing.expectError(error.DeclarationLimit, checkInline(source));
    try checkArchiveInline(source);
    const program = try parse("span{display:block!important}");
    const element: Element = .{ .tag = "span", .archive_attribute_budget = true };
    const style = try program.computeWithContext(element, &.{}, source);
    try std.testing.expectEqual(Display.block, style.display.?);
    try std.testing.expectEqual(Clip.empty_rect, style.clip.?);
    try std.testing.expectError(error.DeclarationLimit, checkArchiveInline(&repeat("display:block;", max_compact_ordinary_declarations + 1)));
}

test "document-scoped host is valid but never selects the root or other elements" {
    const src = ":root,:host{color:green}:host{color:red}";
    try std.testing.expectError(error.UnsupportedSelector, parse(src));
    var program: Program = undefined;
    try parseInto(src, .archive_certified_linked, &program);
    try std.testing.expectEqual(try parseColor("green"), (try program.compute(.{ .tag = "html", .root = true })).color.?);
    try std.testing.expect((try program.compute(.{ .tag = "div" })).color == null);
    try std.testing.expectError(error.UnsupportedSelector, parseInto(":host(.x){color:red}", .archive_certified_linked, &program));
}

test "certified animation delay is typed, independently prioritized and reset by shorthand" {
    var p: Program = undefined;
    const source =
        "main{display:none;animation:bounce .8s linear infinite;animation-delay:-800ms,calc(100ms + 50ms)!important}" ++
        "main{animation:none 2s 1s}" ++
        "p{display:none;animation-delay:inherit}" ++
        "section{animation-delay:-.8s;animation:none}" ++
        "i{animation:bounce .8s infinite;animation-delay:-.65s}";
    try parseInto(source, .certified_linked, &p);
    const main = try p.compute(.{ .tag = "main" });
    try std.testing.expectEqual(AnimationEffect.none, main.animation_effect.?);
    try std.testing.expectEqual(2, main.animation_delay.?.len);
    try std.testing.expectEqual(-0.8, main.animation_delay.?.seconds[0]);
    try std.testing.expectApproxEqAbs(0.15, main.animation_delay.?.seconds[1], 1e-15);
    const paragraph = try p.computeWithParent(.{ .tag = "p" }, &.{.{ .tag = "main" }}, null, main);
    try std.testing.expectEqual(main.animation_delay, paragraph.animation_delay);
    const reset = try p.compute(.{ .tag = "section" });
    try std.testing.expectEqualSlices(f64, &.{0}, reset.animation_delay.?.seconds[0..reset.animation_delay.?.len]);
    try std.testing.expectError(error.UncertifiedComputedValue, p.compute(.{ .tag = "i" }));
    try std.testing.expectError(error.UnsupportedProperty, parse("i{animation-delay:-1s}"));
}

test "inactive backdrop never changes non-backdrop members of a document reset" {
    const raw = "*,:after,:before,::backdrop{box-sizing:border-box;margin:0}::backdrop{margin:10px!important}";
    try std.testing.expectError(error.UnsupportedSelector, parse(raw));
    var program: Program = undefined;
    try parseInto(raw, .archive_certified_linked, &program);
    const element: Element = .{ .tag = "div" };
    const style = try program.compute(element);
    try std.testing.expectEqual(BoxSizing.border_box, style.box_sizing.?);
    try std.testing.expectEqual(MarginLength{ .px = 0 }, style.margin_left.?);
    try std.testing.expectError(error.UnsupportedSelector, program.computeGeneratedWithScratch(.archive_inactive_backdrop, element, &.{}, .{}, std.testing.allocator, std.testing.allocator));
}

test "tab-size number cascades and inherits without reinterpreting lengths" {
    const a = std.testing.allocator;
    const program = try parse("main{tab-size:4}div{tab-size:2.5}p{tab-size:initial}section{--s:5;tab-size:var(--s)}");
    const root = try program.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(@as(f64, 4), root.style.tab_size.?.space_multiple);
    try std.testing.expectEqual(@as(f64, 4), (try program.computeResolved(.{ .tag = "span" }, &.{}, null, root, a)).style.tab_size.?.space_multiple);
    try std.testing.expectEqual(@as(f64, 2.5), (try program.compute(.{ .tag = "div" })).tab_size.?.space_multiple);
    try std.testing.expectEqual(@as(f64, 8), (try program.compute(.{ .tag = "p" })).tab_size.?.space_multiple);
    try std.testing.expectEqual(@as(f64, 5), (try program.compute(.{ .tag = "section" })).tab_size.?.space_multiple);
    for ([_][]const u8{ "4px", "-2", "4_1", "NaN", "2000" }) |bad| try std.testing.expectError(error.UnsupportedValue, parseLonghand("tab_size", bad));
}

test "font settings preserve real variant choices through vars inherit and shorthand reset" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = ":root{--settings:'cv02', 'cv11';font-feature-settings:var(--settings,normal);font-variation-settings:var(--none,normal)}div{font:16px Inter}span{font-feature-settings:'cv02' 0,'ss02'}";
    const program = try parse(source);
    const root = try program.computeResolved(.{ .tag = "html", .root = true }, &.{}, null, .{}, a);
    try std.testing.expectEqual(FontVariations.normal, root.style.font_variation_settings.?);
    var tags: [7][4]u8 = undefined;
    try std.testing.expectEqualSlices([4]u8, &.{ "cv02".*, "cv11".* }, root.style.font_feature_settings.?.write(&tags));
    const child = try program.computeResolved(.{ .tag = "main" }, &.{}, null, root, a);
    try std.testing.expectEqual(root.style.font_feature_settings.?.mask, child.style.font_feature_settings.?.mask);
    const reset = try program.computeResolved(.{ .tag = "div" }, &.{}, null, root, a);
    try std.testing.expect(reset.style.font_feature_settings.?.isNormal());
    try std.testing.expectEqual(FontVariations.normal, reset.style.font_variation_settings.?);
    const override = try program.computeResolved(.{ .tag = "span" }, &.{}, null, root, a);
    try std.testing.expectEqualSlices([4]u8, &.{"ss02".*}, override.style.font_feature_settings.?.write(&tags));
    try std.testing.expectError(error.UnsupportedValue, parse("p{font-variation-settings:'wght' 550}"));
}

test "Chromium discards unrecognized WebKit decoration shorthand before normal cascade" {
    const sheet = try parse("main{text-decoration:underline}a{color:inherit;-webkit-text-decoration:inherit;-webkit-text-decoration:inherit;-webkit-text-decoration:inherit;-webkit-text-decoration:inherit;text-decoration:inherit}span{text-decoration:underline;-WEBKIT-TEXT-DECORATION:none!important}i{-webkit-text-decoration:underline!important;text-decoration:none}");
    const parent = try sheet.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, std.testing.allocator);
    const child = try sheet.computeResolved(.{ .tag = "a" }, &.{}, null, parent, std.testing.allocator);
    try std.testing.expectEqual(TextDecorationLine.underline, child.style.text_decoration_line.?);
    try std.testing.expectEqual(TextDecorationLine.underline, (try sheet.compute(.{ .tag = "span" })).text_decoration_line.?);
    try std.testing.expectEqual(TextDecorationLine.none, (try sheet.compute(.{ .tag = "i" })).text_decoration_line.?);
    try std.testing.expect(!supportsDeclaration("-webkit-text-decoration:inherit"));
    try std.testing.expect(supportsDeclaration("text-decoration:inherit"));
}

test "Chromium vendor focusring rejection is exact outer syntax only" {
    const chrome: SelectorParseProfile = .chromium_158_linux_headless_stock;
    try std.testing.expect(definitelyMalformedSelectorListFor(":-moz-focusring:where(:not(iframe))", chrome));
    try std.testing.expect(definitelyMalformedSelectorListFor("a,:-MOZ-FOCUSRING", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor(":-moz-focusring", .portable));
    try std.testing.expect(!definitelyMalformedSelectorListFor("a:is(:-moz-focusring,a)", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor("[data-x=':-moz-focusring']", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor(":-moz-focusring-extra", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor(":focus-visible", chrome));
}

test "pinned author CSS drops vendor UI-invalid but retains standard form states" {
    const chrome: SelectorParseProfile = .chromium_158_linux_headless_stock;
    try std.testing.expect(definitelyMalformedSelectorListFor(":-moz-ui-invalid", chrome));
    try std.testing.expect(definitelyMalformedSelectorListFor("input,:-MOZ-UI-INVALID", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor(":-moz-ui-invalid", .portable));
    try std.testing.expect(!definitelyMalformedSelectorListFor("input:is(:-moz-ui-invalid,input)", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor("input:user-invalid", chrome));
}

test "only authenticated React metadata widens class and SVG path d byte storage" {
    const C = struct {
        fn multiple(comptime length: usize) [length][]const u8 {
            return @splat("wide");
        }
        fn bytes(comptime length: usize) [length]u8 {
            return @splat('a');
        }
    };
    var e: Element = .{ .tag = "a", .classes = &C.multiple(32), .react_archive_metadata = true };
    try std.testing.expectError(error.ElementLimit, e.validate());
    e.archive_attribute_budget = true;
    try e.validate();
    e.classes = &C.multiple(33);
    try std.testing.expectError(error.ElementLimit, e.validate());
    e.react_archive_metadata = false;
    e.classes = &C.multiple(25);
    try std.testing.expectError(error.ElementLimit, e.validate());

    e = .{ .tag = "path", .archive_attribute_budget = true, .react_archive_metadata = true, .attributes = &.{.{ .name = "d", .value = &C.bytes(4096) }} };
    try std.testing.expectError(error.ElementLimit, e.validate());
    e.react_archive_svg_path = true;
    try e.validate();
    e.attributes = &.{.{ .name = "d", .value = &C.bytes(4097) }};
    try std.testing.expectError(error.ElementLimit, e.validate());
    e.attributes = &.{.{ .name = "data-other", .value = &C.bytes(4096) }};
    try std.testing.expectError(error.ElementLimit, e.validate());
}

test "type-attribute projection recognizes complete input shape, not generic logical lists" {
    try std.testing.expect(archiveAbsentTypedInputShape("input:where([type=button],[TYPE='rESET'],[type=submit])"));
    for ([_][]const u8{ "button:where([type=button])", "input:where(#live)", "input:where([type])", "input:where([type=a],[type=b]) + button", "input:where([type=a] /*trivia*/)", "input:where([type=a s])", "input:where([type=a],)" }) |raw|
        try std.testing.expect(!archiveAbsentTypedInputShape(raw));
}

test "logical hidden attribute tests use case-sensitive author values" {
    const p = try parse("[hidden]:where(:not([hidden=until-found])){display:none!important}");
    const lower: Element = .{ .tag = "div", .attributes = &.{.{ .name = "hidden", .value = "until-found" }} };
    const upper: Element = .{ .tag = "div", .attributes = &.{.{ .name = "HIDDEN", .value = "UNTIL-FOUND" }} };
    const plain: Element = .{ .tag = "div", .attributes = &.{.{ .name = "hidden", .value = "" }} };
    try std.testing.expect((try p.compute(lower)).display == null);
    try std.testing.expectEqual(Display.none, (try p.compute(upper)).display.?);
    try std.testing.expectEqual(Display.none, (try p.compute(plain)).display.?);
    try std.testing.expectError(error.UnsupportedSelector, parse("input:where([type=button]){display:none}"));
}

test "scroll margin is a resolved length distinct from box spacing" {
    const program = try parse("h2{--space:.25rem;scroll-margin-top:calc(var(--space)*32)}p{scroll-margin-top:-1.25px}b{scroll-margin-top:unset}");
    const style = try program.compute(.{ .tag = "h2" });
    try std.testing.expectEqual(@as(f64, 128), style.scroll_margin_top.?);
    try std.testing.expect(style.margin_top == null);
    try std.testing.expectEqual(@as(f64, -1.25), (try program.compute(.{ .tag = "p" })).scroll_margin_top.?);
    try std.testing.expectEqual(@as(f64, 0), (try program.compute(.{ .tag = "b" })).scroll_margin_top.?);
    try std.testing.expectError(error.UnsupportedValue, parse("p{scroll-margin-top:0%}"));
}

test "archive inline containment and auto content visibility are independently typed" {
    try checkArchiveInline("contain:content");
    try checkArchiveInline("padding:0;contain:layout style paint;");
    try checkArchiveInline("content-visibility:auto;contain-intrinsic-height:auto 23px");
    const program = try parse("div { contain:content }");
    try std.testing.expect((try program.compute(.{ .tag = "div" })).contain.?.content());
}

test "substituted margin shorthand computes all edges or resets its winners without recascade" {
    var program: Program = undefined;
    const css =
        ".outer{--gap:1.5rem} .target{margin:var(--gap) 0;margin-right:3px!important}" ++
        ".bad{--gap:red;margin:12px 8px;margin:var(--gap) 7px;margin-left:2px!important}" ++
        ".missing{margin:12px 8px;margin:var(--miss)}";
    try parseInto(css, .certified_linked, &program);
    const parent = try program.compute(.{ .tag = "main", .classes = &.{"outer"} });
    // Keep inherited custom properties alive through the host's computed handle.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const outer = try program.computeResolved(.{ .tag = "main", .classes = &.{"outer"} }, &.{}, null, .{}, a);
    try std.testing.expectEqual(@as(?MarginLength, null), parent.margin_top);
    const inherited = try program.computeResolved(.{ .tag = "p", .classes = &.{"target"} }, &.{.{ .tag = "main", .classes = &.{"outer"} }}, null, outer, a);
    try std.testing.expectEqual(MarginLength{ .px = 24 }, inherited.style.margin_top.?);
    try std.testing.expectEqual(MarginLength{ .px = 24 }, inherited.style.margin_bottom.?);
    try std.testing.expectEqual(MarginLength{ .px = 3 }, inherited.style.margin_right.?);
    const invalid = try program.compute(.{ .tag = "p", .classes = &.{"bad"} });
    try std.testing.expectEqual(@as(?MarginLength, null), invalid.margin_top);
    try std.testing.expectEqual(@as(?MarginLength, null), invalid.margin_right);
    try std.testing.expectEqual(MarginLength{ .px = 2 }, invalid.margin_left.?);
    const missing = try program.compute(.{ .tag = "p", .classes = &.{"missing"} });
    try std.testing.expectEqual(@as(?MarginLength, null), missing.margin_bottom);
}

test "decimal list style cascades as an ordered marker, never disc or none" {
    const p = try parse("ol{list-style-type:decimal}nav{list-style:decimal inside}li.hidden{list-style-type:none}");
    const a = std.testing.allocator;
    const ol = try p.computeResolved(.{ .tag = "ol" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(ListStyle.decimal, ol.style.list_style.?);
    try std.testing.expectEqual(ListStyle.decimal, (try p.computeResolved(.{ .tag = "li" }, &.{}, null, ol, a)).style.list_style.?);
    const override = try p.computeResolved(.{ .tag = "li", .classes = &.{"hidden"} }, &.{}, null, ol, a);
    try std.testing.expectEqual(ListStyle.none, override.style.list_style.?);
    const nav = try p.compute(.{ .tag = "nav" });
    try std.testing.expectEqual(ListStyle.decimal, nav.list_style.?);
    try std.testing.expectEqual(ListStylePosition.inside, nav.list_style_position.?);
}

test "archived auto content visibility accepts intrinsic fallback and holds unresolved CSS image" {
    try checkArchiveInline("content-visibility:auto");
    try checkArchiveInline("contain-intrinsic-height:auto 23px");
    try checkArchiveInline("contain-intrinsic-height:auto none");
    try checkArchiveInline("height:113px");
    try checkArchiveInline("color:transparent");
    try checkArchiveInline("background-image:url(/images/home/videos/documentary.webp)");
    const unproved = try parse("div{background-image:url(/images/home/videos/documentary.webp)}");
    try std.testing.expectError(error.UnprovedBackgroundImageRoute, unproved.compute(.{ .tag = "div" }));
    const program = try parse("div{content-visibility:auto;contain-intrinsic-height:auto 23px}");
    const style = try program.compute(.{ .tag = "div" });
    try std.testing.expectEqual(ContentVisibility.auto, style.content_visibility.?);
    try std.testing.expectEqual(IntrinsicHeight{ .remembered = true, .fallback_px = 23 }, style.contain_intrinsic_height.?);
}

test "marker ancestry accepts only its fully delimited positive topology" {
    const shape = archiveMarkerAncestry(".prose ol li:where(:not(.not-prose,.not-prose *))::marker").?;
    try std.testing.expectEqualStrings("prose", shape.class);
    try std.testing.expectEqualStrings("ol", shape.list);
    for ([_][]const u8{ ".prose ol li ::marker", ".prose>ol li::marker", ".prose ol li::marker,h1", ".prose ol li::before", ".prose ol li::marker:focus" }) |raw|
        try std.testing.expect(archiveMarkerAncestry(raw) == null);
}

test "square remains distinct from disc and decimal" {
    const sheet = try parse("ul{list-style:square outside}p{list-style-type:decimal}");
    try std.testing.expectEqual(ListStyle.square, (try sheet.compute(.{ .tag = "ul" })).list_style.?);
    try std.testing.expectEqual(ListStylePosition.outside, (try sheet.compute(.{ .tag = "ul" })).list_style_position.?);
    try std.testing.expectEqual(ListStyle.decimal, (try sheet.compute(.{ .tag = "p" })).list_style.?);
}

test "logical padding respects physical precedence, direction, and CSS shorthand" {
    const program = try parse("a{padding-left:3px;padding-inline-start:4px}b{padding-inline-start:4px;padding-left:3px}c{padding-inline-start:4px;padding-right:3px!important;direction:rtl}d{direction:rtl;padding-block-start:5px;padding-inline-end:6px}i{padding-inline-start:7px}i{padding-left:8px}u{padding-left:8px}u{padding-inline-start:7px}p{--edge:3px 5px;padding-block:2px;padding-inline:var(--edge)}");
    try std.testing.expectEqual(PaddingLength{ .px = 4 }, (try program.compute(.{ .tag = "a" })).padding_left.?);
    try std.testing.expectEqual(PaddingLength{ .px = 3 }, (try program.compute(.{ .tag = "b" })).padding_left.?);
    try std.testing.expectEqual(PaddingLength{ .px = 3 }, (try program.compute(.{ .tag = "c" })).padding_right.?);
    const d = try program.compute(.{ .tag = "d" });
    try std.testing.expectEqual(PaddingLength{ .px = 5 }, d.padding_top.?);
    try std.testing.expectEqual(PaddingLength{ .px = 6 }, d.padding_left.?);
    try std.testing.expectEqual(PaddingLength{ .px = 8 }, (try program.compute(.{ .tag = "i" })).padding_left.?);
    try std.testing.expectEqual(PaddingLength{ .px = 7 }, (try program.compute(.{ .tag = "u" })).padding_left.?);
    try std.testing.expectEqual(PaddingLength{ .px = 9 }, (try program.computeWithContext(.{ .tag = "i" }, &.{}, "padding-inline-start:9px")).padding_left.?);
    const shorthand = try program.compute(.{ .tag = "p" });
    try std.testing.expectEqual(PaddingLength{ .px = 3 }, shorthand.padding_left.?);
    try std.testing.expectEqual(PaddingLength{ .px = 5 }, shorthand.padding_right.?);
    try std.testing.expectEqual(PaddingLength{ .px = 2 }, shorthand.padding_bottom.?);
}

test "logical padding maps inheritance to the child's physical side" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const p = try parse("body{direction:rtl;padding-right:13px;padding-left:7px}h2{direction:ltr;padding-inline-start:var(--missing,inherit);padding-inline-end:2.5%;padding-block-end:calc(1em * 2)}h3{direction:ltr;padding-inline-start:inherit}");
    const parent = try p.computeResolved(.{ .tag = "body" }, &.{}, null, .{}, alloc);
    const child = try p.computeResolved(.{ .tag = "h2" }, &.{}, null, parent, alloc);
    try std.testing.expectEqual(PaddingLength{ .px = 7 }, child.style.padding_left.?);
    try std.testing.expectEqual(PaddingLength{ .percent = 2.5 }, child.style.padding_right.?);
    try std.testing.expectEqual(PaddingLength{ .px = 32 }, child.style.padding_bottom.?);
    const direct = try p.computeResolved(.{ .tag = "h3" }, &.{}, null, parent, alloc);
    try std.testing.expectEqual(PaddingLength{ .px = 7 }, direct.style.padding_left.?);
    const loser = try parse("p{padding-inline-start:var(--bad);padding-left:5px}");
    try std.testing.expectEqual(PaddingLength{ .px = 5 }, (try loser.compute(.{ .tag = "p" })).padding_left.?);
}

test "authored underline maps distinct geometry and correct reset boundaries" {
    const program = try parse("div{text-underline-offset:3px;text-decoration-thickness:2px}p{text-decoration:underline}hr{text-decoration-thickness:2px!important;text-decoration:underline}b{text-underline-offset:-2px}");
    const alloc = std.testing.allocator;
    const parent = try program.computeResolved(.{ .tag = "div" }, &.{}, null, .{}, alloc);
    const child = try program.computeResolved(.{ .tag = "p" }, &.{}, null, parent, alloc);
    try std.testing.expectEqual(UnderlineLength{ .px = 3 }, child.style.text_underline_offset.?);
    try std.testing.expect(child.style.text_decoration_thickness.? == .auto);
    try std.testing.expectEqual(UnderlineLength{ .px = 2 }, (try program.compute(.{ .tag = "hr" })).text_decoration_thickness.?);
    try std.testing.expectEqual(UnderlineLength{ .px = -2 }, (try program.compute(.{ .tag = "b" })).text_underline_offset.?);
    try std.testing.expectError(error.UnsupportedValue, parse("p{text-decoration-thickness:1.5px}"));
}

test "archive hover positive proof holds only for a complete outer branch" {
    try std.testing.expect(archivePositiveHover(".prose a:hover:where(:not(.not-prose,.not-prose *))"));
    try std.testing.expect(archivePositiveHover("div:hover a"));
    for ([_][]const u8{ "a:not(:hover)", "a:is(:hover,p)", "a:has(:hover)", "a:hover,p", "a:hover:hover()", "[x=':hover']", "a:hover:unknown", "a:hover::before" }) |raw|
        try std.testing.expect(!archivePositiveHover(raw));
    try std.testing.expectError(error.UnsupportedSelector, parse("a:hover{display:block}"));
}

test "authenticated missing background preserves winning URL and distinct HTTP outcome" {
    var sheet = try parse("div{background-color:#112233;background-image:url('/stamp.svg')}");
    const target: Element = .{ .tag = "div" };
    try std.testing.expectError(error.UnprovedBackgroundImageRoute, sheet.compute(target));
    const Query = struct {
        var evidence: u8 = 0;
        fn read(_: *const anyopaque, path: []const u8) ?StaticBackground.MissingStatus {
            return if (std.mem.eql(u8, path, "/stamp.svg")) .gone else null;
        }
    };
    sheet.offline_images = .{ .ctx = &Query.evidence, .read = Query.read };
    const style = try sheet.compute(target);
    const image = style.background_image.?;
    try std.testing.expectEqualStrings("url('/stamp.svg')", image.raw);
    try std.testing.expectEqualStrings("/stamp.svg", image.external_root.?);
    try std.testing.expectEqual(StaticBackground.MissingStatus.gone, image.unavailable.?);
    try std.testing.expect(!StaticBackground.none(image));
    try std.testing.expect(!StaticBackground.paints(image));
    try std.testing.expectEqual(Color{ .r = 17, .g = 34, .b = 51 }, style.background_color.?);
    try checkArchiveInline("background-image:url(/images/home/videos/documentary.webp)");
    try checkArchiveInline("background-size:4px 4px,4px 4px;background-repeat:no-repeat;background-position:calc(100% - 20px) calc(1px + 50%),calc(100% - 16px) calc(1px + 50%);background-image:linear-gradient(45deg,transparent 50%,currentColor 50%),linear-gradient(135deg,currentColor 50%,transparent 50%)");
    try std.testing.expectError(error.UnsupportedValue, checkArchiveInline("background-size:4px 4px,4px 4px;background-repeat:no-repeat;background-position:calc(100% - 20px) calc(1px + 50%),calc(100% - 16px) calc(1px + 50%);background-image:linear-gradient(45deg,transparent 40%,currentColor 50%),linear-gradient(135deg,currentColor 50%,transparent 50%)"));
}

test "logical margin keeps signed and auto values, mapping block and inline winners" {
    const p = try parse("p{--space:4px;margin-block:calc(var(--space) * 16) -2px;margin-inline:auto 3px;direction:rtl}b{margin-inline-start:8px;margin-left:3px!important}i{margin:1px;margin-block-start:-4px}");
    const m = try p.compute(.{ .tag = "p" });
    try std.testing.expectEqual(MarginLength{ .px = 64 }, m.margin_top.?);
    try std.testing.expectEqual(MarginLength{ .px = -2 }, m.margin_bottom.?);
    try std.testing.expect(m.margin_right.? == .auto);
    try std.testing.expectEqual(MarginLength{ .px = 3 }, m.margin_left.?);
    try std.testing.expectEqual(MarginLength{ .px = 3 }, (try p.compute(.{ .tag = "b" })).margin_left.?);
    try std.testing.expectEqual(MarginLength{ .px = -4 }, (try p.compute(.{ .tag = "i" })).margin_top.?);
}

test "ordinary descendant overapproximation never erases an unknown selector" {
    const shape = archiveDescendantAncestry(".prose figure:where(:not(.not-prose,.not-prose *)) figcaption:where(:not(.not-prose,.not-prose *))").?;
    try std.testing.expectEqualStrings("prose", shape.class);
    try std.testing.expectEqualStrings("figure", shape.intermediate);
    try std.testing.expectEqualStrings("figcaption", shape.subject);
    for ([_][]const u8{ ".prose>figure figcaption", ".prose figure+figcaption", ".prose figure figcaption, h1", ".prose figure figcaption::after", ".prose figure *", ".prose figure figcaption:unknown" }) |raw|
        try std.testing.expect(archiveDescendantAncestry(raw) == null);
}

test "inset half clips the independent border-box path, with no visible partial claim" {
    const p = try parse("span{clip-path:inset( 50% );clip:auto}i{clip-path:inset(50%);clip-path:none}");
    const clipped = try p.compute(.{ .tag = "span" });
    try std.testing.expectEqual(@as(ClipPath, .empty_border_box), clipped.clip_path.?);
    try std.testing.expectEqual(Clip.auto, clipped.clip.?);
    try std.testing.expectEqual(@as(ClipPath, .none), (try p.compute(.{ .tag = "i" })).clip_path.?);
    try std.testing.expectError(error.UnsupportedValue, parse("span{clip-path:inset(49%)}"));
    try std.testing.expectError(error.UnsupportedValue, parse("span{clip-path:inset(50%) content-box}"));
}

test "logical inset retains actual physical winner, percentages and auto" {
    const pg = try parse("p{inset:1px;direction:rtl;--x:-5% 0;inset-inline:var(--x);inset-block:calc(2px + 1px) auto}i{inset-inline-start:8px;left:3px!important}b{inset-inline-start:initial}");
    const out = try pg.compute(.{ .tag = "p" });
    try std.testing.expectEqual(Offset{ .px = 0 }, out.left.?);
    try std.testing.expectEqual(Offset{ .percent = -5 }, out.right.?);
    try std.testing.expectEqual(Offset{ .length_percentage = .{ .px = 3, .percent = 0 } }, out.top.?);
    try std.testing.expect(out.bottom.? == .auto);
    try std.testing.expectEqual(Offset{ .px = 3 }, (try pg.compute(.{ .tag = "i" })).left.?);
    try std.testing.expect((try pg.compute(.{ .tag = "b" })).left.? == .auto);
}

test "isolation is independently cascaded and noninherited" {
    const p = try parse("main{isolation:isolate}span{isolation:inherit}b{isolation:unset}");
    const root = try p.compute(.{ .tag = "main" });
    try std.testing.expectEqual(Isolation.isolate, root.isolation.?);
    try std.testing.expect((try p.computeWithParent(.{ .tag = "p" }, &.{}, null, root)).isolation == null);
    try std.testing.expectEqual(Isolation.isolate, (try p.computeWithParent(.{ .tag = "span" }, &.{}, null, root)).isolation.?);
    try std.testing.expectEqual(Isolation.auto, (try p.computeWithParent(.{ .tag = "b" }, &.{}, null, root)).isolation.?);
}

test "place-content retains independent winning block and inline alignment recipes" {
    const extra = "div {--axis:end center; place-content:var(--axis); justify-content:right!important} " ++
        ".second{place-content:unset} .third{place-content:space-between end!important;align-content:start} " ++
        ".parent{place-content:space-around center} .child{place-content:inherit}";
    const sheet = try parse(extra);
    const first = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(JustifyContent.end, first.align_content.?);
    try std.testing.expectEqual(JustifyContent.right, first.justify_content.?);
    const second = try sheet.compute(.{ .tag = "div", .classes = &.{"second"} });
    try std.testing.expectEqual(JustifyContent.normal, second.align_content.?);
    try std.testing.expectEqual(JustifyContent.right, second.justify_content.?);
    const third = try sheet.compute(.{ .tag = "div", .classes = &.{"third"} });
    try std.testing.expectEqual(JustifyContent.space_between, third.align_content.?);
    try std.testing.expectEqual(JustifyContent.end, third.justify_content.?);
    try std.testing.expectError(error.UnsupportedValue, parse(".bad{place-content:left}"));
    try std.testing.expectError(error.UnsupportedValue, parse(".bad{place-content:first baseline start}"));
}

test "pinned Chromium rejects the exact legacy MS placeholder author token only in unforgiving selector lists" {
    const chrome = SelectorParseProfile.chromium_158_linux_headless_stock;
    try std.testing.expect(definitelyMalformedSelectorListFor("input:-ms-input-placeholder,textarea:-ms-input-placeholder", chrome));
    try std.testing.expect(definitelyMalformedSelectorListFor("input:-MS-input-placeholder,.known", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor("input:-ms-input-placeholder", .portable));
    try std.testing.expect(!definitelyMalformedSelectorListFor(":is(:-ms-input-placeholder,.known)", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor("input::placeholder", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor("input:-ms-input-placeholder-more", chrome));
    try std.testing.expect(!definitelyMalformedSelectorListFor("[data-marker=':-ms-input-placeholder']", chrome));
}

test "captured complex where keeps escaped names, direct parent, negated last-child and zero specificity" {
    const css = "p{height:9px}:where(.sp\\.5>:not(:last-child)){width:22px;height:5px}";
    var program: Program = undefined;
    try parseInto(css, .archive_certified_linked, &program);
    const leaf: Element = .{ .tag = "p" };
    const parent: Element = .{ .tag = "div", .classes = &.{"sp.5"} };
    const matched = try program.computeWithContext(leaf, &.{parent}, null);
    try std.testing.expectEqual(Width{ .px = 22 }, matched.width.?);
    try std.testing.expectEqual(Height{ .px = 9 }, matched.height.?);
    var last = leaf;
    last.last_child = true;
    try std.testing.expect((try program.computeWithContext(last, &.{parent}, null)).width == null);
    try std.testing.expect((try program.computeWithContext(leaf, &.{ .{ .tag = "div" }, parent }, null)).width == null);
    const list = ":where(.a\\,b,.second)>p{width:13px}";
    try parseInto(list, .archive_certified_linked, &program);
    try std.testing.expectEqual(Width{ .px = 13 }, (try program.computeWithContext(leaf, &.{.{ .tag = "div", .classes = &.{"a,b"} }}, null)).width.?);
    try std.testing.expectError(error.UnsupportedSelector, parse(css));
    var decoded: [128]u8 = undefined;
    try std.testing.expectEqualStrings("sp.5", archiveRequiredSingleLogicalClass(":where(.sp\\.5>:not(:last-child))", &decoded).?);
    try std.testing.expect(archiveRequiredSingleLogicalClass(":where(.sp\\.5, .other)", &decoded) == null);
    try std.testing.expect(archiveRequiredSingleLogicalClass(":where(:not(.sp\\.5))", &decoded) == null);
}
pub const BoxDecorationBreak = enum { slice, clone };
pub const TextBoxTrim = enum { none, start, end, both };
pub const TextBoxEdge = struct {
    over: enum { text, cap } = .text,
    under: enum { text, alphabetic } = .text,
};

fn textBoxTrim(raw: []const u8) ParseError!TextBoxTrim {
    return keyword(raw, TextBoxTrim, &.{ .{ "none", .none }, .{ "trim-start", .start }, .{ "trim-end", .end }, .{ "trim-both", .both } });
}

fn textBoxEdge(raw: []const u8) ParseError!TextBoxEdge {
    var tokens: Visual.Tokens = .{ .raw = raw };
    const first = (try tokens.next()) orelse return error.UnsupportedValue;
    const second = (try tokens.next()) orelse return if (std.ascii.eqlIgnoreCase(first, "auto") or std.ascii.eqlIgnoreCase(first, "text")) .{} else error.UnsupportedValue;
    if (try tokens.next() != null) return error.UnsupportedValue;
    return .{
        .over = try keyword(first, @FieldType(TextBoxEdge, "over"), &.{ .{ "text", .text }, .{ "cap", .cap } }),
        .under = try keyword(second, @FieldType(TextBoxEdge, "under"), &.{ .{ "text", .text }, .{ "alphabetic", .alphabetic } }),
    };
}

test "font-relative decoration shorthand preserves real fractional thickness and transparent ink" {
    const p = try parse("p{font-size:24px;text-decoration:underline .075em rgba(0,0,0,0)}i{font-size:20px;text-decoration:red solid underline .1em}b{text-decoration-color:red!important;text-decoration:underline 1.5px transparent}");
    const transparent = try p.compute(.{ .tag = "p" });
    try std.testing.expectEqual(TextDecorationLine.underline, transparent.text_decoration_line.?);
    try std.testing.expectApproxEqAbs(@as(f64, 1.8), transparent.text_decoration_thickness.?.fractional_px, 0.000001);
    try std.testing.expectEqual(@as(u8, 0), transparent.text_decoration_color.?.rgba.a);
    const solid_ink = try p.compute(.{ .tag = "i" });
    try std.testing.expectEqual(@as(i8, 2), solid_ink.text_decoration_thickness.?.px);
    try std.testing.expectEqual(@as(u8, 255), solid_ink.text_decoration_color.?.rgba.r);
    try std.testing.expectEqual(@as(u8, 255), (try p.compute(.{ .tag = "b" })).text_decoration_color.?.rgba.a);
}

test "logical border axes cascade against physical widths styles and colors in actual direction" {
    const program = try parse("div{border:solid red 1px;--edge:double;direction:rtl; border-inline-style:var(--edge);border-inline-width:4px 6px;border-inline-start-color:#0000ff;border-right-width:2px!important}.late{border-right:1px solid #00ff00}.block{border-block-width:2px 5px;border-bottom-width:7px}");
    const e = try program.compute(.{ .tag = "div", .classes = &.{ "late", "block" } });
    const edges = e.borders.?.edges;
    try std.testing.expectEqual(@as(u32, 2), edges[0].width);
    try std.testing.expectEqual(@as(u32, 2), edges[1].width);
    try std.testing.expectEqual(@as(u32, 7), edges[2].width);
    try std.testing.expectEqual(@as(u32, 6), edges[3].width);
    try std.testing.expectEqual(Visual.Style.solid, edges[1].style);
    try std.testing.expectEqual(Visual.Style.double, edges[3].style);
    try std.testing.expectEqual(BorderColor{ .rgb = .{ .r = 0, .g = 255, .b = 0 } }, edges[1].color);
}

test "logical border priority follows same-rule source and separate inherited physical side" {
    const sheet = try parse(
        ".a{border:1px solid red;border-left-color:blue;border-inline-start-color:green}" ++
            ".b{border:1px solid red;border-inline-start-color:green;border-left-color:blue}" ++
            ".parent{direction:rtl;border:solid;border-left-width:7px;border-right-width:13px}" ++
            ".child{direction:ltr;border:solid;border-inline-start-width:inherit}",
    );
    const a = try sheet.compute(.{ .tag = "div", .classes = &.{"a"} });
    const b = try sheet.compute(.{ .tag = "div", .classes = &.{"b"} });
    try std.testing.expectEqual(BorderColor{ .rgb = .{ .r = 0, .g = 128, .b = 0 } }, a.borders.?.edges[3].color);
    try std.testing.expectEqual(BorderColor{ .rgb = .{ .r = 0, .g = 0, .b = 255 } }, b.borders.?.edges[3].color);
    const parent = try sheet.compute(.{ .tag = "section", .classes = &.{"parent"} });
    const child = try sheet.computeWithParent(.{ .tag = "div", .classes = &.{"child"} }, &.{}, null, parent);
    try std.testing.expectEqual(@as(u32, 7), child.borders.?.edges[3].width);
    try std.testing.expectEqual(@as(u32, 3), child.borders.?.edges[1].width);
}

test "SVG stroke declaration beats presentation but presentation beats inheritance" {
    const src = ".owner{stroke:blue;stroke-width:4px}.override{stroke:currentcolor;stroke-width:2}";
    const sheet = try parse(src);
    const parent = try sheet.compute(.{ .tag = "div", .classes = &.{"owner"} });
    var glyph: Element = .{ .tag = "svg", .attributes = &.{
        .{ .name = "stroke", .value = "red" }, .{ .name = "stroke-width", .value = "1.5" },
    } };
    const plain = try sheet.computeWithParent(glyph, &.{}, null, parent);
    try std.testing.expectEqualDeep(SvgFill{ .rgb = .{ .r = 255, .g = 0, .b = 0 } }, plain.stroke.?);
    try std.testing.expectEqual(@as(f64, 1.5), plain.stroke_width.?.scalar);
    glyph.classes = &.{"override"};
    const authored = try sheet.computeWithParent(glyph, &.{}, null, parent);
    try std.testing.expectEqual(SvgFill.current_color, authored.stroke.?);
    try std.testing.expectEqual(@as(f64, 2), authored.stroke_width.?.scalar);
    try std.testing.expectError(error.UnsupportedValue, parse("svg{stroke:url(#retained)}"));
}

test "linked animation delays resolve typed var arithmetic, equal zero, and source order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const program = try a.create(Program);
    defer a.destroy(program);
    try parseCertifiedCaptureFor("body{--base-delay:.1s}i{animation-delay:calc(var(--base-delay)*0),calc(var(--base-delay)*3),calc(-1 * var(--base-delay))}u{animation-delay:1s!important;animation-delay:calc(var(--base-delay)*2)}b{animation-delay:3s;animation-delay:var(--missing)}s{animation-delay:3s;animation-delay:calc(var(--wrong)*0);--wrong:2px}span{animation-delay:var(--inherit,inherit)}", program, a, null, .archive_certified_linked);
    const body = try program.computeResolved(.{ .tag = "body" }, &.{}, null, .{}, a);
    const delayed = (try program.computeResolved(.{ .tag = "i" }, &.{}, null, body, a)).style.animation_delay.?;
    try std.testing.expectEqual(@as(u8, 3), delayed.len);
    try std.testing.expectEqual(@as(f64, 0), delayed.seconds[0]);
    try std.testing.expectApproxEqAbs(@as(f64, 0.3), delayed.seconds[1], 1e-15);
    try std.testing.expectApproxEqAbs(@as(f64, -0.1), delayed.seconds[2], 1e-15);
    const strong = (try program.computeResolved(.{ .tag = "u" }, &.{}, null, body, a)).style.animation_delay.?;
    try std.testing.expectEqual(@as(f64, 1), strong.seconds[0]);
    for ([_][]const u8{ "b", "s" }) |tag| {
        const invalid = (try program.computeResolved(.{ .tag = tag }, &.{}, null, body, a)).style.animation_delay.?;
        try std.testing.expectEqual(@as(f64, 0), invalid.seconds[0]);
    }
    const src = try program.computeResolved(.{ .tag = "i" }, &.{}, null, body, a);
    const child = (try program.computeResolved(.{ .tag = "span" }, &.{}, null, src, a)).style.animation_delay.?;
    try std.testing.expectEqualDeep(delayed, child);
}

test "font variant numeric and the later low-level override are independently inherited" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const program = try parse("main{--tab:tabular-nums;font-variant-numeric:var(--unused,) var(--tab,)}span{font-feature-settings:'tnum' off}i{font:16px Inter}b{font-variant-numeric:normal}");
    const parent = try program.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(FontNumeric.tabular, parent.style.font_variant_numeric.?);
    var slots: [7][4]u8 = undefined;
    const child = try program.computeResolved(.{ .tag = "span" }, &.{}, null, parent, a);
    try std.testing.expectEqual(FontNumeric.tabular, child.style.font_variant_numeric.?);
    try std.testing.expect((child.style.font_feature_settings orelse FontFeatures{}).withTabular(true).isNormal());
    const reset = try program.computeResolved(.{ .tag = "i" }, &.{}, null, parent, a);
    try std.testing.expectEqual(FontNumeric.normal, reset.style.font_variant_numeric.?);
    const other = try program.computeResolved(.{ .tag = "b" }, &.{}, null, parent, a);
    try std.testing.expectEqual(FontNumeric.normal, other.style.font_variant_numeric.?);
    const enabled = (try FontFeatures.parse("'cv02' on, 'tnum' off, 'tnum' on")).withTabular(true);
    try std.testing.expectEqualSlices([4]u8, &.{ "cv02".*, "tnum".* }, enabled.write(&slots));
    try std.testing.expectError(error.UnsupportedValue, parse("p{font-variant-numeric:oldstyle-nums}"));
}

test "closed archive-only initial transition bindings preserve ordinary declarations" {
    const source = "p{--dur:250ms;transition-property:color,display,--line;transition-duration:var(--dur,var(--fallback));transition-timing-function:var(--ease,linear);opacity:.25}";
    const compiled = try std.testing.allocator.create(Program);
    defer std.testing.allocator.destroy(compiled);
    try parseInto(source, .archive_initial_certified_linked, compiled);
    try std.testing.expectEqual(@as(u8, 3), compiled.ruleView()[0].declarations.initial_transition_count);
    try std.testing.expectEqual(@as(?f64, 0.25), (try compiled.compute(.{ .tag = "p" })).opacity);
    try std.testing.expectError(error.UnsupportedProperty, parseInto(source, .archive_certified_linked, compiled));
    try std.testing.expectError(error.UnsupportedValue, parseInto("p{transition-duration:var(--dur,env(foo))}", .archive_initial_certified_linked, compiled));
}

test "positive single is-child wildcard admits exact class absence only" {
    var out: [128]u8 = undefined;
    const css = ":is(.\\*\\:mb-\\[5cqw\\]>*)";
    try std.testing.expectEqualStrings("*:mb-[5cqw]", archiveRequiredSingleLogicalClass(css, &out).?);
    for ([_][]const u8{ css ++ ",span", ":is(.a>*,span)", ":is(.a),span", ":is(:not(.a)>*)", ":not(.a>*)", ":is(> .a)", ":is(.a>>*)" }) |selector|
        try std.testing.expect(archiveRequiredSingleLogicalClass(selector, &out) == null);
    var program: Program = undefined;
    try parseInto(css ++ "{margin-bottom:12px}", .archive_certified_linked, &program);
    const live = Element{ .tag = "div", .classes = &.{"*:mb-[5cqw]"} };
    const child = Element{ .tag = "span" };
    try std.testing.expect((try program.computeWithContext(child, &.{live}, null)).margin_bottom != null);
    try std.testing.expect((try program.computeWithContext(child, &.{}, null)).margin_bottom == null);
}

test "text-wrap mode and style cascade separately from white-space collapse" {
    const source = "p{white-space:pre-wrap;text-wrap-style:balance;text-wrap:nowrap}" ++
        "q{text-wrap-mode:nowrap!important;white-space:pre-wrap}" ++
        "i{text-wrap:nowrap;white-space:normal}" ++
        "div{white-space:pre;text-wrap:wrap}" ++
        "u{white-space:break-spaces;text-wrap-mode:nowrap}" ++
        "s{--ws:pre-wrap;white-space:var(--ws);text-wrap:nowrap}" ++
        "b{white-space:initial;text-wrap-mode:nowrap}";
    const p = try parse(source);
    const first = try p.compute(.{ .tag = "p" });
    try std.testing.expectEqual(WhiteSpace.pre, first.white_space.?);
    try std.testing.expectEqual(TextWrapMode.nowrap, first.text_wrap_mode.?);
    try std.testing.expectEqual(TextWrapStyle.auto, first.text_wrap_style.?);
    try std.testing.expectEqual(WhiteSpace.pre, (try p.compute(.{ .tag = "q" })).white_space.?);
    try std.testing.expectEqual(WhiteSpace.normal, (try p.compute(.{ .tag = "i" })).white_space.?);
    try std.testing.expectEqual(WhiteSpace.pre_wrap, (try p.compute(.{ .tag = "div" })).white_space.?);
    try std.testing.expectError(error.UncertifiedComputedValue, p.compute(.{ .tag = "u" }));
    try std.testing.expectEqual(WhiteSpace.pre, (try p.compute(.{ .tag = "s" })).white_space.?);
    try std.testing.expectEqual(WhiteSpace.nowrap, (try p.compute(.{ .tag = "b" })).white_space.?);
}

test "measured archive capacity uses actual rule boundaries and preserves independent caps" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const p = try a.create(Program);
    const measured = comptime repeat("p{display:block}", 414);
    try parseMeasuredCertifiedCaptureFor(&measured, p, a, null, .archive_initial_history_free_certified_linked);
    try std.testing.expectEqual(414, p.count);
    try std.testing.expectEqual(414, p.ruleView().len);
    try std.testing.expectEqual(max_captured_selectors, p.selectorView().len);
    try std.testing.expectEqual(max_captured_parts, p.partView().len);
    try std.testing.expectEqual(1, try archiveCaptureRuleCount("/*{ }*/p::after{content:\"{}\"}"));
    try std.testing.expectError(error.RuleLimit, parseMeasuredCertifiedCaptureFor(&(comptime repeat("p{display:block}", max_archive_captured_rules + 1)), p, a, null, .archive_initial_certified_linked));
    try std.testing.expectEqual(414, p.count); // preflight rejection preserves previous program
    try std.testing.expectError(error.RuleLimit, parseCertifiedCaptureInto(&measured, p, a, null));
    try std.testing.expectError(error.RuleLimit, parseCertifiedCaptureFor(&measured, p, a, null, .archive_initial_history_free_certified_linked));
}

test "archive reserve out-of-memory retains program and releases partial reservations" {
    const gpa = std.testing.allocator;
    const p = try gpa.create(Program);
    defer gpa.destroy(p);
    try parseInto("p{display:block}", .inline_only, p);
    for (0..3) |failure| {
        var forced = std.testing.FailingAllocator.init(gpa, .{ .fail_index = failure });
        try std.testing.expectError(error.OutOfMemory, parseMeasuredCertifiedCaptureFor("p{display:none}", p, forced.allocator(), null, .archive_initial_certified_linked));
        try std.testing.expectEqual(1, p.count);
        try std.testing.expect(p.captured == null);
        try std.testing.expectEqual(Display.block, (try p.compute(.{ .tag = "p" })).display.?);
        try std.testing.expectEqual(forced.allocated_bytes, forced.freed_bytes);
    }
}

test "only positive outer class proves absence for a compound with negated hover" {
    var buffer: [128]u8 = undefined;
    try std.testing.expectEqualStrings("not-hover:opacity-75", archiveRequiredCompoundClass(".not-hover\\:opacity-75:not(:hover)", &buffer).?);
    for ([_][]const u8{ ".guard:not(:hover),p", ":not(.guard)", ".guard:missing-selector", ".guard:not(:hover)>p", ".guard:hover::before" }) |selector| try std.testing.expect(archiveRequiredCompoundClass(selector, &buffer) == null);
}

test "deep selector outer-class absence uses CSS tokens not matcher depth" {
    const deep = ".group-not-has-peer-not-data-active\\:underline:is(:where(.group):not(:has(:is(:where(.peer):not([data-active])~*))) *)";
    var buffer: [128]u8 = undefined;
    try std.testing.expectEqualStrings("group-not-has-peer-not-data-active:underline", archiveRequiredDeepPositiveClass(deep, &buffer).?);
    try std.testing.expectEqualStrings("test,1", archiveRequiredDeepPositiveClass(".test\\,1:is(a[data-name=')'] b:is(i))", &buffer).?);
    try std.testing.expectEqualStrings("test", archiveRequiredDeepPositiveClass(".test:is(a,b)", &buffer).?);
    for ([_][]const u8{ deep ++ ",p", deep ++ " p", ".test:is(a,b),p", ".test:is(a))", ".test:is()", ".test:not(a:is(b))", ".test:is(::before)", ":not(.test):is(a)" }) |raw| try std.testing.expect(archiveRequiredDeepPositiveClass(raw, &buffer) == null);
}

test "ARIA value comparison stays literal through nested selector functions" {
    const raw = ".group-not-aria-selected\\/option\\:hidden:is(:where(.group\\/option):not([aria-selected=true]) *){display:none}";
    const target: Element = .{ .tag = "div", .classes = &.{"group-not-aria-selected/option:hidden"} };
    var group: Element = .{ .tag = "section", .classes = &.{"group/option"} };
    var compiled: Program = undefined;
    try parseInto(raw, .archive_certified_linked, &compiled);
    try std.testing.expectEqual(@as(?Display, .none), (try compiled.computeWithContext(target, &.{group}, null)).display);
    group.attributes = &.{.{ .name = "aria-selected", .value = "true" }};
    try std.testing.expectEqual(@as(?Display, null), (try compiled.computeWithContext(target, &.{group}, null)).display);
    group.attributes = &.{.{ .name = "aria-selected", .value = "TRUE" }};
    try std.testing.expectEqual(@as(?Display, .none), (try compiled.computeWithContext(target, &.{group}, null)).display);
    group.attributes = &.{.{ .name = "aria-selected", .value = "signal-TRUE" }};
    const explicit = try parse("section:is([aria-selected$=true i]){display:none}");
    try std.testing.expectEqual(@as(?Display, .none), (try explicit.compute(group)).display);
    try std.testing.expectError(error.UnsupportedSelector, parse("input:is([type=hidden]){display:none}"));
}

test "archive group hover needs a parsed positive singleton functional witness" {
    try std.testing.expect(archiveRequiredNestedHover(".group-hover\\:bg-sky-400\\/15:is(:where(.group):hover *)"));
    try std.testing.expect(archiveRequiredNestedHover(".x:where(.group:hover *)"));
    for ([_][]const u8{
        ".x:is(.group:hover *, .always)", ".x:not(.group:hover *)",        ".x:is(:not(:hover) *)",
        ".x:is(:where(.group:hover) *)",  ".x:is(.group:hover *),.always", ".x:is([data-label=':hover'])",
        ".x:is(.group:hover *)::before",  ".x:is(.group:hover *) .child",
    }) |selector| try std.testing.expect(!archiveRequiredNestedHover(selector));
}

test "archive pseudo class host proof checks whole selector boundaries" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    for ([_][]const u8{ ".only\\:fixture:first-line", ".only\\:fixture::FIRST-LINE", ".only\\:fixture::marker", ".only\\:fixture \t::marker", ".only\\:fixture ::-webkit-details-marker" }) |simple|
        try std.testing.expectEqualStrings("only:fixture", archiveRequiredPseudoHostClass(simple, &decoded).?);
    for ([_][]const u8{ ".only\\:fixture :first-line", ".only\\:fixture::marker,p", ".only\\:fixture > ::marker", ".only\\:fixture::marker:hover", ".only\\:fixture:first-line+div", ".only\\:fixture:is(::marker)" }) |complex|
        try std.testing.expect(archiveRequiredPseudoHostClass(complex, &decoded) == null);
}

test "classic generated pseudo classes require an exact direct host" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    for ([_][]const u8{ ":first-letter", "::first-letter", ":before", "::before", ":after", "::after", "::placeholder" }) |suffix| {
        var buffer: [80]u8 = undefined;
        const direct = try std.fmt.bufPrint(&buffer, ".host\\:fixture{s}", .{suffix});
        try std.testing.expectEqualStrings("host:fixture", archiveRequiredPseudoHostClass(direct, &decoded).?);
        const desc = try std.fmt.bufPrint(&buffer, ".host\\:fixture {s}", .{suffix});
        try std.testing.expect(archiveRequiredPseudoHostClass(desc, &decoded) == null);
    }
}

test "Chromium legacy Unicode scalar proof stays separate from portable identifier syntax" {
    var out: [max_archive_class_proof_bytes]u8 = undefined;
    const arrow = ".after\\:content-\\[\\'_↗\\'\\]:after";
    try std.testing.expect(archiveRequiredPseudoHostClass(arrow, &out) == null);
    try std.testing.expectEqualStrings("after:content-['_↗']", archiveRequiredPseudoHostClassFor(arrow, &out, .chromium_158_linux_headless_stock).?);
    try std.testing.expectEqualStrings("↗rest", archiveRequiredPseudoHostClassFor(".↗rest::after", &out, .chromium_158_linux_headless_stock).?);
    try std.testing.expect(archiveRequiredPseudoHostClassFor(".class\xED\xA0\x80::after", &out, .chromium_158_linux_headless_stock) == null);
    try std.testing.expect(archiveRequiredPseudoHostClassFor(".class↗,p::after", &out, .chromium_158_linux_headless_stock) == null);
}

test "fragment target selector requires a witness in both positive and negated forms" {
    var program = try parse("p{width:8px}p:target{width:1px}p:not(:target){height:4px}");
    try std.testing.expectError(error.UnsupportedSelector, program.compute(.{ .tag = "p" }));
    const current = try program.compute(.{ .tag = "p", .fragment_target = true });
    try std.testing.expectEqual(Width{ .px = 1 }, current.width.?);
    try std.testing.expect(current.height == null);
    const other = try program.compute(.{ .tag = "p", .fragment_target = false });
    try std.testing.expectEqual(Width{ .px = 8 }, other.width.?);
    try std.testing.expect(other.height != null);
}

test "an outer class is mandatory regardless of alternatives inside is" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    const class = "open:border-black/10";
    const raw = ".open\\:border-black\\/10:is([open],:popover-open,:open)";
    try std.testing.expectEqualStrings(class, archiveRequiredDeepPositiveClass(raw, &decoded).?);
    try std.testing.expectEqualStrings(class, archiveRequiredDeepPositiveClass(raw ++ ":is([data-v='x,y'],:where(.a,.b))", &decoded).?);
    for ([_][]const u8{
        raw ++ ",p",             raw ++ " +p",         raw ++ "::before",      ".a:is(:open,,[open])",
        ".a:is(:open,::before)", ".a:is([open,:open)", ".a:is([open],:open,)",
    }) |unsupported| try std.testing.expect(archiveRequiredDeepPositiveClass(unsupported, &decoded) == null);
}

test "archive form proof requires a complete selector with a mandatory class" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    try std.testing.expectEqualStrings("default:outline-2", archiveRequiredFormStateClass(".default\\:outline-2:DEFAULT", &decoded).?);
    try std.testing.expectEqualStrings("checked:a,b", archiveRequiredFormStateClass(".checked\\:a\\,b:checked", &decoded).?);
    for ([_][]const u8{
        ".probe:default,.another", ".probe :default",     ".probe:default + input",
        ".probe:default::before",  ".probe:nosuchpseudo", ".probe:default()",
        ".probe:not(:default)",
    }) |sel| try std.testing.expect(archiveRequiredFormStateClass(sel, &decoded) == null);
}

test "positive archive hover decodes class escapes without mistaking them for state" {
    const actual = ".hover\\:border-gray-950\\/25:hover";
    try std.testing.expect(!archivePositiveHover(actual));
    try std.testing.expect(archivePositiveHoverFor(actual, true));
    try std.testing.expect(archivePositiveHoverFor(".hover\\:complex:hover > .child\\/active", true));
    for ([_][]const u8{
        ".hover\\:border-gray-950\\/25", ".hover\\:example:not(:hover)", ".item:where(:hover,.other)",
        "[data-state=':hover']",         actual ++ ",.always",           actual ++ "::after",
        actual ++ ":hover()",
    }) |bad| try std.testing.expect(!archivePositiveHoverFor(bad, true));
}

test "archive singleton logical selector can require ancestor hover without an outer class" {
    const actual = ":is(.hover\\:\\*\\:text-white\\/85:hover>*)";
    try std.testing.expect(archiveRequiredNestedHover(actual));
    try std.testing.expect(archiveRequiredNestedHover(":where(.hover\\:\\*\\:text-white\\/85:hover>*)"));
    for ([_][]const u8{
        ":is(.probe:hover>*, .always)", ":not(.probe:hover>*)",
        ":is(.probe\\:hover>*)",        ":is(:not(:hover)>*)",
        actual ++ ",.always",           actual ++ "::before",
        "span" ++ actual,               actual ++ ":first-child",
    }) |unsupported| try std.testing.expect(!archiveRequiredNestedHover(unsupported));
}

test "archive file button requires positive hover on its direct host" {
    const actual = ".hover\\:file\\:bg-violet-100:hover::file-selector-button";
    try std.testing.expect(archiveRequiredFileButtonHostHover(actual));
    for ([_][]const u8{
        ".x:hover ::file-selector-button",      ".x:hover>input::file-selector-button",
        ".x:not(:hover)::file-selector-button", ".x\\:hover::file-selector-button",
        ".x:hover::file-selector-button:hover", actual ++ ",.live",
    }) |unsupported| try std.testing.expect(!archiveRequiredFileButtonHostHover(unsupported));
}

test "form class proof accepts a whole positive state chain without assuming its state" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    const actual = ".focus\\:invalid\\:border-pink-500:focus:invalid";
    try std.testing.expectEqualStrings("focus:invalid:border-pink-500", archiveRequiredFormStateClass(actual, &decoded).?);
    try std.testing.expectEqualStrings("test", archiveRequiredFormStateClass(".test:FOCUS-VISIBLE:checked:required", &decoded).?);
    for ([_][]const u8{
        actual ++ ",.live",       actual ++ "::before",    actual ++ ":",
        ".a:focus:not(:invalid)", ".a:focus:invalid()",    ".a:focus:invalid[data-x]",
        ".a:focus :invalid",      ".a:focus:invalid-more", ".a:focus:invalid:checked:enabled:valid",
    }) |unsupported| try std.testing.expect(archiveRequiredFormStateClass(unsupported, &decoded) == null);
}

test "archive mandatory class witness does not infer active state" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    const actual = ".active\\:bg-blue-600:active";
    try std.testing.expectEqualStrings("active:bg-blue-600", archiveRequiredFormStateClass(actual, &decoded).?);
    try std.testing.expectEqualStrings("compound", archiveRequiredFormStateClass(".compound:ACTIVE:disabled", &decoded).?);
    for ([_][]const u8{
        ".x:activate",        ".x:not(:active)",  ".x:active()", ".x\\:active",
        actual ++ "::before", actual ++ ",.live", "a:active",
    }) |unknown| try std.testing.expect(archiveRequiredFormStateClass(unknown, &decoded) == null);
}

test "archive focus descendant witness requires complete positive host conjunction" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    const actual = ".has-focus-visible\\:outline-2:has(:focus-visible)";
    try std.testing.expectEqualStrings("has-focus-visible:outline-2", archiveRequiredFocusVisibleDescendantClass(actual, &decoded).?);
    try std.testing.expectEqualStrings("other,token", archiveRequiredFocusVisibleDescendantClass(".other\\,token:HAS(:FOCUS-VISIBLE)", &decoded).?);
    for ([_][]const u8{
        ".a:has(:not(:focus-visible))", ".a:not(:has(:focus-visible))", ".a:has(:focus-visible,.always)",
        ".a:has(> :focus-visible)",     ".a:has(:focus-visible )",      ".a :has(:focus-visible)",
        actual ++ ",.live",             actual ++ "::after",            actual ++ " > input",
    }) |unsupported| try std.testing.expect(archiveRequiredFocusVisibleDescendantClass(unsupported, &decoded) == null);
}

test "archive compound mandatory class survives an interacting disabled state" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    const actual = ".sm\\:hover\\:active\\:disabled\\:opacity-75:hover:active:disabled";
    try std.testing.expectEqualStrings("sm:hover:active:disabled:opacity-75", archiveRequiredFormStateClass(actual, &decoded).?);
    for ([_][]const u8{
        ".missing:hover:active:disabled()",     ".missing:not(:hover):active:disabled",
        ".missing:hover:is(:active,:disabled)", ".missing:hover:active:disabled::after",
        actual ++ ",.unconditional",            actual ++ " + button",
    }) |unsupported| try std.testing.expect(archiveRequiredFormStateClass(unsupported, &decoded) == null);
}

test "required archived class gates positive filtering and bounded pseudo attachment" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    try std.testing.expectEqualStrings("xl:nth-[4n+1]:line-y", archiveRequiredFilteredHostClass(".xl\\:nth-\\[4n\\+1\\]\\:line-y:nth-child(4n+1):before", &decoded).?);
    try std.testing.expectEqualStrings("xl:nth-[4n+1]:line-y", archiveRequiredFilteredHostClass(".xl\\:nth-\\[4n\\+1\\]\\:line-y:nth-child(4n+1):after", &decoded).?);
    try std.testing.expectEqualStrings("ltr:ml-3", archiveRequiredFilteredHostClass(".ltr\\:ml-3:where(:not(:lang(ae),:lang(ar),:lang(arc),:lang(bcc),:lang(bqi),:lang(ckb),:lang(dv),:lang(fa),:lang(glk),:lang(he),:lang(ku),:lang(mzn),:lang(nqo),:lang(pnb),:lang(ps),:lang(sd),:lang(ug),:lang(ur),:lang(yi)),[dir=ltr],[dir=ltr] *)", &decoded).?);
    try std.testing.expectEqualStrings("rtl:mr-3", archiveRequiredFilteredHostClass(".rtl\\:mr-3:where(:is(:lang(ae),:lang(ar),:lang(arc),:lang(bcc),:lang(bqi),:lang(ckb),:lang(dv),:lang(fa),:lang(glk),:lang(he),:lang(ku),:lang(mzn),:lang(nqo),:lang(pnb),:lang(ps),:lang(sd),:lang(ug),:lang(ur),:lang(yi)),[dir=rtl],[dir=rtl] *)", &decoded).?);
    try std.testing.expectEqualStrings("rtl:ml-0", archiveRequiredFilteredHostClass(".rtl\\:ml-0:where(:is(:lang(ae),:lang(ar),:lang(arc),:lang(bcc),:lang(bqi),:lang(ckb),:lang(dv),:lang(fa),:lang(glk),:lang(he),:lang(ku),:lang(mzn),:lang(nqo),:lang(pnb),:lang(ps),:lang(sd),:lang(ug),:lang(ur),:lang(yi)),[dir=rtl],[dir=rtl] *)", &decoded).?);
    try std.testing.expectEqualStrings("dark:marker:text-[color-mix(in_oklab,var(--color-gray-300)_35%,transparent)]", archiveRequiredFilteredHostClass(".dark\\:marker\\:text-\\[color-mix\\(in_oklab\\,var\\(--color-gray-300\\)_35\\%\\,transparent\\)\\]:where(.dark,.dark *) ::marker", &decoded).?);
    try std.testing.expectEqualStrings("dark:marker:text-[color-mix(in_oklab,var(--color-gray-300)_35%,transparent)]", archiveRequiredFilteredHostClass(".dark\\:marker\\:text-\\[color-mix\\(in_oklab\\,var\\(--color-gray-300\\)_35\\%\\,transparent\\)\\]:where(.dark,.dark *)::marker", &decoded).?);
    try std.testing.expectEqualStrings("dark:marker:text-[color-mix(in_oklab,var(--color-gray-300)_35%,transparent)]", archiveRequiredFilteredHostClass(".dark\\:marker\\:text-\\[color-mix\\(in_oklab\\,var\\(--color-gray-300\\)_35\\%\\,transparent\\)\\]:where(.dark,.dark *) ::-webkit-details-marker", &decoded).?);
    try std.testing.expectEqualStrings("dark:marker:text-[color-mix(in_oklab,var(--color-gray-300)_35%,transparent)]", archiveRequiredFilteredHostClass(".dark\\:marker\\:text-\\[color-mix\\(in_oklab\\,var\\(--color-gray-300\\)_35\\%\\,transparent\\)\\]:where(.dark,.dark *)::-webkit-details-marker", &decoded).?);
    try std.testing.expectEqualStrings("dark:file:bg-violet-600", archiveRequiredFilteredHostClass(".dark\\:file\\:bg-violet-600:where(.dark,.dark *)::file-selector-button", &decoded).?);
    try std.testing.expectEqualStrings("dark:file:text-violet-100", archiveRequiredFilteredHostClass(".dark\\:file\\:text-violet-100:where(.dark,.dark *)::file-selector-button", &decoded).?);
    try std.testing.expectEqualStrings("dark:open:border-gray-700/50", archiveRequiredFilteredHostClass(".dark\\:open\\:border-gray-700\\/50:where(.dark,.dark *):is([open],:popover-open,:open)", &decoded).?);
    try std.testing.expectEqualStrings("dark:open:bg-gray-950/50", archiveRequiredFilteredHostClass(".dark\\:open\\:bg-gray-950\\/50:where(.dark,.dark *):is([open],:popover-open,:open)", &decoded).?);
    for ([_][]const u8{
        ".a:not(.dark)::marker",           ".a:where(.dark)::marker:hover",        ".a:where(.dark) ::file-selector-button",
        ".a:where(.dark) > ::marker",      ".a:where(.dark,,.other)::marker",      ".a:where(.dark)::marker,.live",
        ".a:where(::before)::marker",      ".a:where(.dark):not(.source)::marker", ".a:where(.dark):where()",
        ".a:nth-child(4n+1 of .b):before", ".a:nth-child(4n+1) :before",           ".a:nth-child(4n+1):before:hover",
    }) |selector| try std.testing.expect(archiveRequiredFilteredHostClass(selector, &decoded) == null);
}

test "late archive missing classes remain necessary through complete lexical shapes" {
    var decoded: [max_archive_class_proof_bytes]u8 = undefined;
    try std.testing.expectEqualStrings("[&.is-dragging]:cursor-grabbing", archiveRequiredTwoClassState(".\\[\\&\\.is-dragging\\]\\:cursor-grabbing.is-dragging", &decoded).?);
    try std.testing.expectEqualStrings("[&.is-dragging]:active:cursor-grabbing", archiveRequiredTwoClassState(".\\[\\&\\.is-dragging\\]\\:active\\:cursor-grabbing.is-dragging:active", &decoded).?);
    try std.testing.expectEqualStrings("**:[.line]:**:not-data-indent:animate-flash-code", archiveRequiredDoubleDescendantClass(":is(:is(.\\*\\*\\:\\[\\.line\\]\\:\\*\\*\\:not-data-indent\\:animate-flash-code *).line *):not([data-indent])", &decoded).?);
    try std.testing.expectEqualStrings("DocSearch-Hit", archiveRequiredFilteredAttributeAncestorClass(".DocSearch-Hit[aria-selected=true] [title=\"Remove this search from favorites\"]:before:where()", &decoded).?);
    for ([_][]const u8{ ".a.b:active,.live", ".a.b:not(:active)", ".a .b", ".a.b::after", ".a.b:active()" }) |x|
        try std.testing.expect(archiveRequiredTwoClassState(x, &decoded) == null);
    for ([_][]const u8{
        ":is(:is(.a *, .live).b *):not([hidden])", ":is(:is(.a *).b *, .live):not([hidden])",
        ":is(:is(.a *).b *):not([hidden=true])",   ":is(:is(.a *).b *):not([hidden]),.live",
        ":not(:is(.a *).b *):not([hidden])",       ":is(:is(.a + *).b *):not([hidden])",
    }) |x| try std.testing.expect(archiveRequiredDoubleDescendantClass(x, &decoded) == null);
    for ([_][]const u8{
        ".a[data-on=yes] [title=x]:before:where(.other)", ".a[data-on=yes] [title=x]:before:where(),.live",
        ".a[data-on=yes]>[title=x]:before:where()",       ".a[data-on=yes i] [title=x]:before:where()",
        ".a[data-on=yes] .other[title=x]:before:where()", ".a[data-on=yes] [title]:before:where()",
    }) |x| try std.testing.expect(archiveRequiredFilteredAttributeAncestorClass(x, &decoded) == null);
}

test "min-height lh reads the element computed line-height, not an actual line box" {
    const program = try parse(".parent{font-size:10px;line-height:1.5}.solid{line-height:15px}.child{font-size:20px;min-height:1lh}.direct{line-height:22px}.variable{--m:2lh;min-height:var(--m)}");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parent = try program.computeResolved(.{ .tag = "div", .classes = &.{"parent"} }, &.{}, null, .{}, a);
    const fixed = try program.computeResolved(.{ .tag = "div", .classes = &.{ "parent", "solid" } }, &.{}, null, .{}, a);
    const selector: Element = .{ .tag = "div", .classes = &.{"child"} };
    try std.testing.expectEqual(@as(?Height, .{ .px = 30 }), (try program.computeResolved(selector, &.{}, null, parent, a)).style.min_height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 15 }), (try program.computeResolved(selector, &.{}, null, fixed, a)).style.min_height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 22 }), (try program.computeResolved(.{ .tag = "div", .classes = &.{ "child", "direct" } }, &.{}, null, parent, a)).style.min_height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 60 }), (try program.computeResolved(.{ .tag = "div", .classes = &.{ "child", "variable" } }, &.{}, null, parent, a)).style.min_height);
    try std.testing.expectError(error.UncertifiedComputedValue, program.computeResolved(selector, &.{}, null, .{}, a));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, program.computeResolved(selector, &.{}, "line-height:12.5px", parent, a));
}

test "archived escaped logical descendant computes the genuine subject min-height" {
    var program: Program = undefined;
    try parseInto(":is(.\\*\\*\\:\\[\\.line\\]\\:not-last\\:min-h-lh *).line:not(:last-child){min-height:1lh;line-height:20px}", .archive_certified_linked, &program);
    const host: Element = .{ .tag = "code", .classes = &.{"**:[.line]:not-last:min-h-lh"} };
    const subject: Element = .{ .tag = "span", .classes = &.{"line"} };
    try std.testing.expectEqual(@as(?Height, .{ .px = 20 }), (try program.computeWithContext(subject, &.{host}, null)).min_height);
    try std.testing.expectEqual(@as(?Height, null), (try program.computeWithContext(subject, &.{}, null)).min_height);
    var last = subject;
    last.last_child = true;
    try std.testing.expectEqual(@as(?Height, null), (try program.computeWithContext(last, &.{host}, null)).min_height);
}

test "exact immutable archive capacity crosses legacy ceilings and remains checked" {
    const a = std.testing.allocator;
    const program = try a.create(Program);
    defer a.destroy(program);
    var storage = std.heap.ArenaAllocator.init(a);
    defer storage.deinit();
    const allocator = storage.allocator();
    const profile: SourceProfile = .archive_initial_history_free_certified_linked;
    const repeated: usize = 1151;
    const rule = ".a>i,.b>b{color:red}";
    const final = ".a>i,.b>b{color:green}";
    const css = try allocator.alloc(u8, repeated * rule.len + final.len);
    for (0..repeated) |i| @memcpy(css[i * rule.len ..][0..rule.len], rule);
    @memcpy(css[repeated * rule.len ..], final);
    const plan: ExactArchiveCapacity = .{ .rules = repeated + 1, .selectors = (repeated + 1) * 2, .compounds = (repeated + 1) * 4 };
    try std.testing.expectError(error.RuleLimit, parseCertifiedCaptureFor(css, program, allocator, null, profile));
    try std.testing.expectError(error.RuleLimit, parseMeasuredCertifiedCaptureFor(css, program, allocator, null, profile));
    try std.testing.expectError(error.SourceLimit, parseExactInitialArchiveCapture(css, program, allocator, null, .archive_certified_linked, plan));
    try parseExactInitialArchiveCapture(css, program, allocator, null, profile, plan);
    try std.testing.expectEqual(plan.rules, program.ruleView().len);
    try std.testing.expectEqual(plan.selectors, program.selectorView().len);
    try std.testing.expectEqual(plan.compounds, program.partView().len);
    const result = (try program.computeResolved(.{ .tag = "i" }, &.{.{ .tag = "div", .classes = &.{"a"} }}, null, .{}, allocator)).style;
    try std.testing.expectEqual(Color{ .r = 0, .g = 128, .b = 0 }, result.color.?);
    try std.testing.expectError(error.RuleLimit, parseExactInitialArchiveCapture("", program, allocator, null, profile, .{ .rules = max_exact_initial_archive_rules + 1, .selectors = 0, .compounds = 0 }));
    try std.testing.expectError(error.SelectorLimit, parseExactInitialArchiveCapture("", program, allocator, null, profile, .{ .rules = 1, .selectors = max_exact_initial_archive_selectors + 1, .compounds = 0 }));
    try std.testing.expectError(error.SelectorLimit, parseExactInitialArchiveCapture("", program, allocator, null, profile, .{ .rules = 1, .selectors = 1, .compounds = max_exact_initial_archive_compounds + 1 }));
    try std.testing.expectError(error.InvalidSyntax, parseExactInitialArchiveCapture("p{color:red}", program, allocator, null, profile, .{ .rules = 1, .selectors = 2, .compounds = 2 }));
    try std.testing.expectError(error.SelectorLimit, parseExactInitialArchiveCapture(".a>i{color:red}", program, allocator, null, profile, .{ .rules = 1, .selectors = 1, .compounds = 1 }));
}

test "deferred gap resolves typed calc and validates both shorthand axes" {
    const div: Element = .{ .tag = "div" };
    const equal = try (try parse("div{--spacing:.25rem;gap:calc(var(--spacing) * 8)}")).compute(div);
    try std.testing.expectEqual(@as(?u32, 32), equal.row_gap);
    try std.testing.expectEqual(Columns.Gap{ .px = 32 }, equal.column_gap.?);
    const mixed = try (try parse("div{--u:2px;gap:calc(var(--u) * 3) calc(var(--u) + 7px);row-gap:3px}")).compute(div);
    try std.testing.expectEqual(@as(?u32, 3), mixed.row_gap);
    try std.testing.expectEqual(Columns.Gap{ .px = 9 }, mixed.column_gap.?);
    const clamped = try (try parse("div{--u:2px;gap:calc(var(--u) - 8px) normal}")).compute(div);
    try std.testing.expectEqual(@as(?u32, 0), clamped.row_gap);
    try std.testing.expectEqual(Columns.Gap.normal, clamped.column_gap.?);
    try std.testing.expectError(error.UncertifiedComputedValue, (try parse("div{--u:2px;gap:calc(var(--u) * 3) calc(5% + 1px);column-gap:9px}")).compute(div));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, (try parse("div{--u:2.5px;gap:calc(var(--u) * 1)}")).compute(div));
}

test "certified computed shadow stack keeps one real inset and rejects a second" {
    const transparent = "0 0 #0000";
    const stack = transparent ++ ", inset 0 0 0 1px color-mix(in oklab,oklch(.13 .028 261.692) 8%,transparent), " ++ transparent ++ ", " ++ transparent ++ ", " ++ transparent;
    const compressed = try compactInsetShadowStack(stack);
    try std.testing.expect(compressed == .inset);
    try std.testing.expectEqual(@as(u32, 1), compressed.inset.spread);
    try std.testing.expectEqual(@as(u8, 20), compressed.inset.color.a);
    try std.testing.expect((try compactInsetShadowStack(transparent ++ ",0px 0px transparent")) == .none);
    try std.testing.expectError(error.UnsupportedValue, compactInsetShadowStack("0 0 #001f, " ++ stack));
    try std.testing.expectError(error.UnsupportedValue, compactInsetShadowStack("inset 0 0 0 2px red, " ++ stack));
    try std.testing.expectError(error.UnsupportedValue, compactInsetShadowStack("inset 0 0 0 2px currentColor, " ++ transparent));
    try std.testing.expectError(error.UnsupportedValue, compactInsetShadowStack("0 0 #abg0, " ++ transparent));
    var sheet = try parse("div{--zero:0 0 #0000;--ring:inset 0 0 0 1px red;box-shadow:var(--zero),var(--ring),var(--zero)}");
    sheet.certify_values = true;
    const real = (try sheet.compute(.{ .tag = "div" })).box_shadow.?;
    try std.testing.expectEqual(Color{ .r = 255, .g = 0, .b = 0 }, real.inset.color);
}

test "flex font relative bases resolve after cascade at the item's font and root sizes" {
    var sheet = try parse("html{font-size:18px} div{font-size:20px} span{flex:1 1 4em;font-size:12px} strong{flex-basis:2rem} b{--size:3em;flex:var(--size) 1 1;font-size:10px} i{--size:3em;flex-basis:var(--size);font-size:10px} q{flex-basis:.1em;font-size:12px}");
    sheet.certify_values = true;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const html: Element = .{ .tag = "html", .root = true };
    const div: Element = .{ .tag = "div" };
    const root = try sheet.computeResolved(html, &.{}, null, .{}, a);
    const parent = try sheet.computeResolved(div, &.{html}, null, root, a);
    for ([_][]const u8{ "span", "strong", "b", "i" }, [_]u32{ 48, 36, 30, 30 }) |tag, expected| {
        const result = try sheet.computeResolved(.{ .tag = tag }, &.{ html, div }, null, parent, a);
        try std.testing.expectEqualDeep(@as(?FlexBasis, .{ .px = expected }), result.style.flex_basis);
    }
    try std.testing.expectError(error.UnsupportedFractionalGeometry, sheet.computeResolved(.{ .tag = "q" }, &.{ html, div }, null, parent, a));
}

test "known-invalid unitless flex basis preserves fallback, except after substitution" {
    const sheet = try parse("span{flex:2 3 19px;flex:0 1 4!important} b{flex:2 3 19px;--basis:4;flex:0 1 var(--basis)} i{flex:0 1 0}");
    const span = try sheet.compute(.{ .tag = "span" });
    try std.testing.expectEqualDeep(@as(?FlexBasis, .{ .px = 19 }), span.flex_basis);
    try std.testing.expectEqual(@as(?f64, 2), span.flex_grow);
    try std.testing.expectEqual(@as(?f64, 3), span.flex_shrink);
    const b = try sheet.compute(.{ .tag = "b" });
    try std.testing.expectEqualDeep(@as(?FlexBasis, .auto), b.flex_basis);
    try std.testing.expectEqual(@as(?f64, 0), b.flex_grow);
    try std.testing.expectEqual(@as(?f64, 1), b.flex_shrink);
    const zero = try sheet.compute(.{ .tag = "i" });
    try std.testing.expectEqualDeep(@as(?FlexBasis, .{ .px = 0 }), zero.flex_basis);
    try std.testing.expect(!supportsDeclaration("flex:0 1 4!important"));
    try std.testing.expectError(error.UnsupportedValue, checkInline("flex:0 1 min-content"));
}

test "SVG path proof isolates real linked fill and refuses strokes and opacity" {
    const e: Element = .{ .tag = "path", .classes = &.{"fill-sky-400"} };
    const css = "svg{--color-sky-400:#00bcfe}.fill-sky-400{fill:var(--color-sky-400)}";
    const parsed = try parse(css);
    const parent: Element = .{ .tag = "svg" };
    try std.testing.expect(!parsed.canKeepSvgPrimitivePaint(e, &.{parent}));
    try std.testing.expectEqual(Program.PrimitiveFillProof.owned, parsed.svgPrimitiveFillProof(e, &.{parent}, true));
    try std.testing.expectEqual(Program.PrimitiveFillProof.unchanged, parsed.svgPrimitiveFillProof(.{ .tag = "path" }, &.{parent}, true));
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const host = try parsed.computeResolved(parent, &.{}, null, .{}, a);
    const path = try parsed.computeResolved(e, &.{parent}, null, host, a);
    try std.testing.expectEqual(Color{ .r = 0, .g = 188, .b = 254 }, path.style.fill.?.rgb);
    const danger = try parse(css ++ "path{opacity:.5}");
    try std.testing.expectEqual(Program.PrimitiveFillProof.unproven, danger.svgPrimitiveFillProof(e, &.{parent}, true));
    const stroke = try parse(css ++ "path{stroke:currentColor}");
    try std.testing.expectEqual(Program.PrimitiveFillProof.unproven, stroke.svgPrimitiveFillProof(e, &.{parent}, true));
}

test "physical flex basis uses CSS absolute equivalence and keeps unsupported subpixels held" {
    var sheet = try parse("span{flex:1 2 2.54cm} b{flex-basis:72pt} i{--b:6pc;flex:var(--b) 0 0} q{flex-basis:.5pt}");
    sheet.certify_values = true;
    for ([_][]const u8{ "span", "b", "i" }) |tag| {
        const item = try sheet.compute(.{ .tag = tag });
        try std.testing.expectEqualDeep(@as(?FlexBasis, .{ .px = 96 }), item.flex_basis);
    }
    try std.testing.expectError(error.UnsupportedFractionalGeometry, sheet.compute(.{ .tag = "q" }));
    try std.testing.expectError(error.UnsupportedValue, checkInline("flex-basis:-1cm"));
}

test "shared linear math leaves property percent and invalidity policies distinct" {
    const bases: FontBases = .{ .em = 20, .rem = 16 };
    const linear = (try computedLinearLengthPercentage("calc(1em + 2rem + 15%)", bases)).?;
    try std.testing.expectEqual(@as(f64, 52), linear.px);
    try std.testing.expectEqual(@as(f64, 15), linear.percent);
    try std.testing.expectEqual(@as(?font.LengthPercentage, null), try computedLinearLengthPercentage("calc(1px + )", bases));
    try std.testing.expectError(error.MissingFontViewport, computedLinearLengthPercentage("calc(1vw + 1px)", bases));

    try std.testing.expectEqual(@as(?PaddingLength, .{ .percent = 15 }), try computedSpacingMath("padding_left", "calc(15%)", bases));
    try std.testing.expectEqual(@as(?Width, .{ .percent = 15 }), try computedBoxSizeMath("width", "calc(15%)", bases));
    try std.testing.expectError(error.UncertifiedComputedValue, computedGapComponent("row_gap", "calc(15%)", bases));
    try std.testing.expectEqual(@as(?MarginLength, null), try computedSpacingMath("margin_left", "calc(1px + )", bases));
    try std.testing.expectEqual(@as(?Width, null), try computedBoxSizeMath("width", "calc(1px + )", bases));
    try std.testing.expectError(error.InvalidSyntax, computedGapComponent("row_gap", "calc(1px + )", bases));
    try std.testing.expectEqual(@as(u32, 0), try computedGapComponent("row_gap", "calc(-2px)", bases));
    try std.testing.expectEqual(@as(?MarginLength, .{ .px = -2 }), try computedSpacingMath("margin_left", "calc(-2px)", bases));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, computedGapComponent("row_gap", "calc(2.5px)", bases));
}

test "direct and substituted gap calc share grammar and preserve input meaning" {
    const e: Element = .{ .tag = "div" };
    const direct = try (try parse("div{gap:calc(2px * 3) calc(2px + 5px);row-gap:calc(1rem / 2)}")).compute(e);
    const variable = try (try parse("div{--u:2px;gap:calc(var(--u) * 3) calc(var(--u) + 5px);row-gap:calc(var(--n,1rem) / 2)}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 8), direct.row_gap);
    try std.testing.expectEqual(Columns.Gap{ .px = 7 }, direct.column_gap.?);
    try std.testing.expectEqual(direct.row_gap, variable.row_gap);
    try std.testing.expectEqual(direct.column_gap, variable.column_gap);
    const ignored = try (try parse("div{gap:3px 4px;gap:calc(10px * 2) calc(2) !important;row-gap:calc(1px + ) !important}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 3), ignored.row_gap);
    try std.testing.expectEqual(Columns.Gap{ .px = 4 }, ignored.column_gap.?);
    const reset = try (try parse("div{gap:3px 4px;--bad:2;gap:calc(10px * 2) calc(var(--bad)) !important}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 0), reset.row_gap);
    try std.testing.expectEqual(Columns.Gap.normal, reset.column_gap.?);
    const missing = try (try parse("div{gap:3px 4px;gap:calc(2 * var(--missing))}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 0), missing.row_gap);
    try std.testing.expectEqual(Columns.Gap.normal, missing.column_gap.?);
    const negative = try (try parse("div{gap:calc(1px - 3px) normal}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 0), negative.row_gap);
    try std.testing.expectEqual(Columns.Gap.normal, negative.column_gap.?);

    for ([_][]const u8{ "div{gap:calc(0% + 3px)}", "div{--u:0%;gap:calc(var(--u) + 3px)}" }) |css| {
        const sheet = try parse(css);
        try std.testing.expectError(error.UncertifiedComputedValue, sheet.compute(e));
    }
    for ([_][]const u8{ "div{gap:calc(3vw + 2px)}", "div{--u:3vw;gap:calc(var(--u) + 2px)}" }) |css| {
        var sheet = try parse(css);
        try std.testing.expectError(error.MissingFontViewport, sheet.compute(e));
        sheet.font_viewport = fixedFontViewport(400, 300);
        const accepted = try sheet.compute(e);
        try std.testing.expectEqual(@as(?u32, 14), accepted.row_gap);
        try std.testing.expectEqual(Columns.Gap{ .px = 14 }, accepted.column_gap.?);
    }
    try std.testing.expectError(error.UnsupportedFractionalGeometry, (try parse("div{gap:calc(2.5px)}")).compute(e));
}

test "gap distinguishes proven invalid tokens from held syntax in both cascade phases" {
    const e: Element = .{ .tag = "div" };
    const direct = try (try parse("div{gap:8px; gap:3px red !important; row-gap:-2px; column-gap:red}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 8), direct.row_gap);
    try std.testing.expectEqual(Columns.Gap{ .px = 8 }, direct.column_gap.?);
    const substituted = try (try parse("div{gap:8px; --bad:red; gap:var(--bad,5px)}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 0), substituted.row_gap);
    try std.testing.expectEqual(Columns.Gap.normal, substituted.column_gap.?);
    const separate = try (try parse("div{row-gap:9px; --bad:-2px; gap:var(--bad); column-gap:11px}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 0), separate.row_gap);
    try std.testing.expectEqual(Columns.Gap{ .px = 11 }, separate.column_gap.?);
    const missing = try (try parse("div{gap:8px; gap:var(--missing,5px)}")).compute(e);
    try std.testing.expectEqual(@as(?u32, 5), missing.row_gap);
    try std.testing.expectError(error.UnsupportedValue, parse("div{gap:2dvw}"));
    try std.testing.expectError(error.UnsupportedValue, parse("div{gap:min(2px,3px)}"));
    try std.testing.expectError(error.UnsupportedValue, parse("div{gap:revert-layer}"));
    const held = try parse("div{--pending:10%;gap:var(--pending)}");
    try std.testing.expectError(error.UncertifiedComputedValue, held.compute(e));
}

test "archive input proofs separate escaped required focus-visible activation and hover" {
    try std.testing.expect(archiveAllArmsRequireInput(".focus-visible\\:outline:focus-visible", .focus_visible));
    try std.testing.expect(archiveAllArmsRequireInput(".focus-visible\\:outline:FOCUS-VISIBLE > span, .focus-visible\\:outline-link:focus-visible", .focus_visible));
    try std.testing.expect(archiveAllArmsRequireInput(".active\\:scale-95:active,.active\\:scale-\\[\\.98\\]:active", .active));
    for ([_][]const u8{
        ".focus-visible\\:outline", ".a:focus",               ".a:focus-within",          ".a:hover",
        ".a:focus-visible()",       ".a:not(:focus-visible)", ".a:is(:focus-visible,.b)", ".a:has(:focus-visible)",
        ".a:focus-visible,.b",      ".a:focus-visible,",      ".a:focus-visible::before",
    }) |bad| try std.testing.expect(!archiveAllArmsRequireInput(bad, .focus_visible));
    try std.testing.expect(!archivePositiveHover(".a:focus-visible"));
    try std.testing.expect(!archiveAllArmsRequireInput(".a:focus-visible", .active));
    try std.testing.expectError(error.UnsupportedSelector, parse(".a:focus-visible{color:red}"));
    try std.testing.expectError(error.UnsupportedSelector, parse(".a:active{color:red}"));
}

test "measured quiet linked capacity preserves exact counts and portable declarations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const program = try allocator.create(Program);
    const body = "main>p,main>div{color:red}";
    const exact: ExactArchiveCapacity = .{ .rules = 1, .selectors = 2, .compounds = 4 };
    try parseMeasuredQuietLinkedCapture(body, program, allocator, null, exact);
    try std.testing.expectEqual(@as(usize, 4), program.parts_count);
    try std.testing.expect(!program.sparse_invalid_registration_defaults);
    try std.testing.expectError(error.InvalidSyntax, parseMeasuredQuietLinkedCapture(body, program, allocator, null, .{ .rules = 1, .selectors = 2, .compounds = 5 }));
    try std.testing.expectError(error.SelectorLimit, parseMeasuredQuietLinkedCapture(body, program, allocator, null, .{ .rules = 1, .selectors = 2, .compounds = 3 }));
}

test "typed hover witness retains originating ancestor on terminal generated boxes" {
    const one = ".group:hover .group-hover\\:before\\:animate-\\[shimmer_1s_forwards\\]:before";
    const two = ".group:hover > .before\\:group-hover\\:opacity-100::after";
    try std.testing.expect(archiveAllArmsRequireInput(one, .hover));
    try std.testing.expect(archiveAllArmsRequireInput(one ++ "," ++ two, .hover));
    for ([_][]const u8{
        ".group:hover::before",                           ".group:where(:hover) .item::before",
        ".group:not(:hover) .item::after",                ".group:hover .item::placeholder",
        ".group:hover + .item::before",                   ".group:hover ~ .item::before",
        ".group:hover .item::before > span",              ".group:hover .item::before:hover",
        ".group:hover .item::before,.live .item::before",
    }) |bad| try std.testing.expect(!archiveAllArmsRequireInput(bad, .hover));
    try std.testing.expect(!archivePositiveHover(".group:hover .item::before"));
    try std.testing.expect(!archiveAllArmsRequireInput(".group:focus-visible .item::before", .focus_visible));
    try std.testing.expect(!archiveAllArmsRequireInput(".group:active .item::before", .active));
}

test "DPR one border snapping stays independent from fractional generated spacing" {
    const dpr: FontBases = .{ .em = 16, .rem = 16, .border_device_snap_1x = true };
    const ordinary: FontBases = .{ .em = 16, .rem = 16 };
    const short: font.Length = .{ .unit = .em, .magnitude = 0.3 };
    const hairline: font.Length = .{ .unit = .px, .magnitude = 0.1 };
    try std.testing.expectEqual(@as(u32, 4), try computedLength("border_width", short, dpr));
    try std.testing.expectEqual(@as(u32, 1), try computedLength("border_width", hairline, dpr));
    try std.testing.expectEqual(@as(u32, 0), try computedLength("border_width", .{ .unit = .px, .magnitude = 0 }, dpr));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, computedLength("border_width", short, ordinary));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, computedLength("margin_left", short, dpr));
    var inline_only = ordinary;
    inline_only.retain_generated_inline_margin = true;
    try std.testing.expectEqual(MarginLength{ .px64 = 307 }, try computedLength("margin_left", short, inline_only));
    try std.testing.expectError(error.UnsupportedFractionalGeometry, computedLength("border_width", short, inline_only));
}

test "typed static RTL witness survives escaped classes without rewriting any logical arm" {
    try std.testing.expect(archiveAllArmsRequireRtlAttribute(".rtl\\:-rotate-90:where([dir=rtl],[dir=rtl] *)"));
    try std.testing.expect(archiveAllArmsRequireRtlAttribute(".rtl\\:rotate-0:is([DIR='RtL'],[dir=rtl] *)"));
    try std.testing.expect(archiveAllArmsRequireRtlAttribute("[class*=space-x-]:where([dir=rtl],[dir=rtl] *)>:not([hidden])~:not([hidden])"));
    for ([_][]const u8{
        ".rtl\\:a:where([dir=rtl],.live)",   ".rtl\\:a:where([dir=rtl],[dir=ltr])",
        ".rtl\\:a:not(:where([dir=rtl]))",   ".rtl\\:a:where(:dir(rtl))",
        ".rtl\\:a:where([dir=rtl i])",       ".rtl\\:a:where([dir=rtl] > *)",
        ".rtl\\:a:where([dir=rtl]), .live",  ".rtl\\:a:where([dir=rtl],)",
        ".rtl\\:a:where([dir=rtl])::before",
    }) |s_| try std.testing.expect(!archiveAllArmsRequireRtlAttribute(s_));
    const wants = try parse(".a:where([dir=rtl]){color:red}");
    const mixed = &.{Attribute{ .name = "dir", .value = "RtL" }};
    try std.testing.expectError(error.UnsupportedSelector, wants.compute(.{ .tag = "div", .classes = &.{"a"}, .attributes = mixed }));
}

test "case-folded exact dir is real cascade semantics with bounded namespace evidence" {
    const raw = ".ltr\\:lg\\:bg-\\[length\\:60\\%_100\\%\\]:where([dir=ltr],[dir=ltr] *){background-size:60% 100%}";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p = try a.create(Program);
    try parseInto(raw, .archive_certified_linked, p);
    const hit: Element = .{ .tag = "div", .classes = &.{"ltr:lg:bg-[length:60%_100%]"} };
    const mixed = &.{Attribute{ .name = "dir", .value = "LtR" }};
    const lower = &.{Attribute{ .name = "dir", .value = "ltr" }};
    const parent: Element = .{ .tag = "html", .attributes = mixed, .html_dir_values = .folded };
    const inherited = try p.computeWithContext(hit, &.{parent}, null);
    try std.testing.expectEqualStrings("60% 100%", inherited.background_size.?.raw);
    var direct = hit;
    direct.attributes = lower;
    try std.testing.expectEqualStrings("60% 100%", (try p.compute(direct)).background_size.?.raw);
    direct.attributes = mixed;
    try std.testing.expectError(error.UnsupportedSelector, p.compute(direct));
    direct.html_dir_values = .exact;
    try std.testing.expectEqual(@as(?StaticBackground.Decl, null), (try p.compute(direct)).background_size);
    direct.html_dir_values = .folded;
    try std.testing.expectEqualStrings("60% 100%", (try p.compute(direct)).background_size.?.raw);
    direct.xml_names = true;
    try std.testing.expectEqual(@as(?StaticBackground.Decl, null), (try p.compute(direct)).background_size);
    const explicit = try parse(".a[dir=ltr i]{color:red}.a[dir=ltr s]{background-color:blue}");
    const result = try explicit.compute(.{ .tag = "g", .classes = &.{"a"}, .attributes = mixed, .html_dir_values = .exact });
    try std.testing.expectEqual(Color{ .r = 255, .g = 0, .b = 0 }, result.color.?);
    try std.testing.expectEqual(@as(?Color, null), result.background_color);
}

test "direct SVG fill regards only bounded authored literal physical zero box resets as inert" {
    const e: Element = .{ .tag = "path", .classes = &.{"ink"} };
    const safe = try parse("*{box-sizing:border-box;border:0 solid;margin:0;padding:0}.ink{fill:#123456}");
    try std.testing.expectEqual(Program.PrimitiveFillProof.owned, safe.svgPrimitiveFillProof(e, &.{}, true));
    try std.testing.expectEqual(Program.PrimitiveFillProof.unproven, safe.svgPrimitiveFillProof(e, &.{}, false));
    for ([_][]const u8{ "border:1px solid", "border-style:solid", "border:var(--width) solid", "border-inline:0 solid", "opacity:.5", "stroke:red", "padding-left:0%", "margin-right:0%", "padding-left:1px", "margin-right:-1px" }) |value| {
        var buf: [96]u8 = undefined;
        const sheet = try parse(try std.fmt.bufPrint(&buf, "path{{{s}}}", .{value}));
        try std.testing.expectEqual(Program.PrimitiveFillProof.unproven, sheet.svgPrimitiveFillProof(e, &.{}, true));
    }
}

test "fixed capture recovers confirmed invalid identifiers without ignoring real font tags or sizing gaps" {
    try checkCertifiedCaptureInline("font-feature-settings:tnum;min-width:full;max-width:bogus", false);
    try std.testing.expectError(error.UnsupportedValue, checkInline("font-feature-settings:tnum"));
    try std.testing.expectError(error.UnsupportedValue, checkCertifiedCaptureInline("font-feature-settings:'abce'", false));
    try std.testing.expectError(error.UnsupportedValue, checkCertifiedCaptureInline("max-width:contain", false));
    try std.testing.expect(!provablyInvalidCaptureDeclaration("font-feature-settings", "normal"));
    try std.testing.expect(!provablyInvalidCaptureDeclaration("min-width", "inherit"));
    try std.testing.expect(!provablyInvalidCaptureDeclaration("min-width", "max-content"));
    try std.testing.expect(!provablyInvalidCaptureDeclaration("max-width", "-webkit-fill-available"));
    try std.testing.expect(!provablyInvalidCaptureDeclaration("min-width", "calc(10px)"));
}

test "archived diagonal variable declarations and signed-axis matrix are typed independently" {
    try checkArchiveInline("background-image:linear-gradient(-45.00deg, var(--peel-paper) 23.20px, var(--peel-shade) 61.20px, var(--peel-highlight) 76.20px, var(--peel-crease) 79.20px)");
    try checkArchiveInline("transform:translate(-112px, -112px) matrix(-0.0000, -1.0000, -1.0000, -0.0000, 0, 0)");
    try std.testing.expectError(error.UnsupportedValue, checkArchiveInline("transform:matrix(0,2,-1,0,0,0)"));
}

test "owned SVG ovals can keep typed zero border reset but not CSS ink or deferred widths" {
    const circle: Element = .{ .tag = "circle" };
    const ellipse: Element = .{ .tag = "ellipse" };
    const group: Element = .{ .tag = "g" };
    const svg: Element = .{ .tag = "svg" };
    const ok = try parse("*{box-sizing:border-box;border:0 solid #e5e7eb}");
    for ([_]Element{ circle, ellipse, group }) |primitive| {
        try std.testing.expect(!ok.canKeepSvgPrimitivePaint(primitive, &.{svg}));
        try std.testing.expect(ok.canKeepOwnedSvgOvalPaint(primitive, &.{svg}));
    }
    try std.testing.expect(!ok.canKeepOwnedSvgOvalPaint(.{ .tag = "path" }, &.{svg}));
    for ([_][]const u8{
        "*{border:1px solid #e5e7eb}",
        "circle{fill:red}",
        "circle{stroke:red}",
        "circle{transform:rotate(60deg)}",
        "circle{border-inline-start:0 solid red}",
        "circle{margin:0}",
    }) |css| {
        const unsafe = parse(css) catch |err| {
            try std.testing.expect(err == error.UnsupportedValue);
            continue;
        };
        try std.testing.expect(!unsafe.canKeepOwnedSvgOvalPaint(circle, &.{svg}));
    }
}

test "winning literal transparent provenance is not rounded or inherited alpha" {
    const styles = [_]struct { declarations: []const u8, literal: bool, alpha: ?u8 }{
        .{ .declarations = "background-color:TrAnSpArEnT", .literal = true, .alpha = 0 },
        .{ .declarations = "background-color:red;background-color:transparent", .literal = true, .alpha = 0 },
        .{ .declarations = "background-color:transparent;background-color:red!important", .literal = false, .alpha = 255 },
        .{ .declarations = "background-color:transparent;background-color:rgb(0 0 0 / .001)", .literal = false, .alpha = 0 },
        .{ .declarations = "background-color:transparent;background:0 0", .literal = false, .alpha = 0 },
        .{ .declarations = "background-color:inherit", .literal = false, .alpha = 0 },
        .{ .declarations = "--ink:transparent;background-color:var(--ink)", .literal = false, .alpha = 0 },
        .{ .declarations = "", .literal = false, .alpha = null },
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const parent_program = try parse("div{background-color:transparent}");
    const parent = try parent_program.computeResolved(.{ .tag = "div" }, &.{}, null, .{}, alloc);
    for (styles) |entry| {
        const program = try parse(if (entry.declarations.len == 0) "button{display:flex}" else "button{background-color:transparent}");
        const used = program.computeResolved(.{ .tag = "button" }, &.{}, if (entry.declarations.len == 0) null else entry.declarations, parent, alloc) catch |err| {
            std.debug.print("background provenance case: {s}\n", .{entry.declarations});
            return err;
        };
        try std.testing.expectEqual(entry.literal, used.background_color_literal_transparent);
        try std.testing.expectEqual(entry.alpha, if (used.style.background_color) |color| color.a else null);
    }
}

test "stock computed foreground functions retain bounded partial SDR RGBA" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const mem = arena.allocator();
    const sheet = try mem.create(Program);
    try parseCompactInto("button { --copy-white: #fff; color: color-mix(in oklab, var(--copy-white) 50%, transparent) }" ++
        ".direct { color: color-mix(in srgb, red 25%, transparent) }" ++
        ".wide { color: color-mix(in oklab, color(display-p3 1 0 0) 50%, transparent) }" ++
        ".tiny { color: color-mix(in srgb, white .1%, transparent) }" ++
        ".opaque { color: color-mix(in srgb, white, white) }" ++
        ".clear { color: alpha(from blue / 0) }" ++
        "span { color: inherit }", .archive_initial_certified_linked, sheet, mem);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(.{ .tag = "button" }, &.{}, null, .{}, mem));
    sheet.stock_legacy_rgba_foreground = true;
    const white = try sheet.computeResolved(.{ .tag = "button" }, &.{}, null, .{}, mem);
    try std.testing.expectEqual(@as(?Color, .{ .r = 255, .g = 255, .b = 255, .a = 128 }), white.style.color);
    const red = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"direct"} }, &.{}, null, .{}, mem);
    try std.testing.expectEqual(@as(?Color, .{ .r = 255, .g = 0, .b = 0, .a = 64 }), red.style.color);
    const inherited = try sheet.computeResolved(.{ .tag = "span" }, &.{}, null, white, mem);
    try std.testing.expectEqual(white.style.color, inherited.style.color);
    for ([_][]const u8{ "wide", "tiny" }) |class|
        try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(.{ .tag = "div", .classes = &.{class} }, &.{}, null, .{}, mem));
    const opaque_color = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"opaque"} }, &.{}, null, .{}, mem);
    try std.testing.expectEqual(@as(?Color, .{ .r = 255, .g = 255, .b = 255 }), opaque_color.style.color);
    const clear = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"clear"} }, &.{}, null, .{}, mem);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0, .g = 0, .b = 255, .a = 0 }), clear.style.color);
}

test "pending archived background stays a URL and requires an enrolled ordinary source" {
    const Proof = struct {
        observed: bool = false,
        fn enroll(raw: *anyopaque, source: u16, path: []const u8) bool {
            const self: *@This() = @ptrCast(@alignCast(raw));
            self.observed = source == 19 and std.mem.eql(u8, path, "/unproved.png");
            return self.observed;
        }
    };
    var p = try parse("div{background-image:url(/unproved.png)}html{background-image:url(/unproved.png)}body{background-image:url(/unproved.png)}");
    const el: Element = .{ .tag = "div", .background_consumer = 19 };
    try std.testing.expectError(error.UnprovedBackgroundImageRoute, p.compute(el));
    var proof: Proof = .{};
    p.pending_background_sink = .{ .ctx = &proof, .enroll = Proof.enroll };
    const computed = (try p.compute(el)).background_image.?;
    try std.testing.expect(proof.observed and computed.pending_placement and computed.unavailable == null);
    try std.testing.expect(StaticBackground.paints(computed));
    try std.testing.expectEqualStrings("/unproved.png", computed.external_root.?);
    try std.testing.expectError(error.UnprovedBackgroundImageRoute, p.compute(.{ .tag = "div" }));
    try std.testing.expectError(error.UnprovedBackgroundImageRoute, p.compute(.{ .tag = "html", .background_consumer = 19, .root = true }));
    try std.testing.expectError(error.UnprovedBackgroundImageRoute, p.compute(.{ .tag = "body", .background_consumer = 19 }));
}

test "computed identity transform list retains CSS context through variable substitution" {
    var sheet = try parse("div{--dx:0;--dy:0;--r:0deg;--scale:1;transform:translate3d(var(--dx),var(--dy),0) rotate(var(--r)) skewX(0) skewY(0) scaleX(var(--scale)) scaleY(1)}" ++
        ".empty{transform:none} .real{--dx:4px} .explicit{transform:translate3d(0,0,0) rotate(0) scaleX(1)}");
    sheet.certify_values = true;
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.compute(.{ .tag = "div" }));
    sheet.probe_identity_transform_context = true;
    const original = try sheet.compute(.{ .tag = "div" });
    try std.testing.expect(original.transform.?.identity_context and original.transform.?.enabled);
    const explicit = try sheet.compute(.{ .tag = "p", .classes = &.{"explicit"} });
    try std.testing.expect(explicit.transform.?.identity_context and explicit.transform.?.enabled);
    const absent = try sheet.compute(.{ .tag = "div", .classes = &.{"empty"} });
    try std.testing.expect(!absent.transform.?.identity_context and !absent.transform.?.enabled);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.compute(.{ .tag = "div", .classes = &.{"real"} }));
}

test "computed identity transform exact held authored cascade fragments" {
    var sheet = try parse("div{--tw-translate-x:0;--tw-translate-y:0;--tw-rotate:0;--tw-skew-x:0;--tw-skew-y:0;--tw-scale-x:1;--tw-scale-y:1;transform:translate3d(var(--tw-translate-x),var(--tw-translate-y),0) rotate(var(--tw-rotate)) skewX(var(--tw-skew-x)) skewY(var(--tw-skew-y)) scaleX(var(--tw-scale-x)) scaleY(var(--tw-scale-y))} .shift{--tw-translate-x:4px}");
    sheet.certify_values = true;
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.compute(.{ .tag = "div" }));
    sheet.probe_identity_transform_context = true;
    try std.testing.expect((try sheet.compute(.{ .tag = "div" })).transform.?.identity_context);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.compute(.{ .tag = "div", .classes = &.{"shift"} }));
}

test "parsing into dirty memory leaves no field from its previous contents" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sheet = try a.create(Program);
    @memset(std.mem.asBytes(sheet), 1);
    try parseInto("", .inline_only, sheet);
    const info = @typeInfo(Program).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attrs| {
        if (@typeInfo(Field) != .array)
            try std.testing.expectEqualDeep(comptime attrs.defaultValue(Field).?, @field(sheet, name));
    }
    @memset(std.mem.asBytes(sheet), 1);
    try parseCompactInto("div{transform:translate3d(0,0,0) rotate(0deg)} p{color:color-mix(in srgb, red 25%, transparent)}", .archive_initial_certified_linked, sheet, a);
    try std.testing.expect(sheet.compact_variables and sheet.checked_capture_values and !sheet.layer_aware);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(.{ .tag = "div" }, &.{}, null, .{}, a));
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(.{ .tag = "p" }, &.{}, null, .{}, a));
}

test "computed identity transform renderer API default certifies no unknown context" {
    var css = try parse("body{transform:translate3d(0,0,0) rotate(0deg)} aside{transform:translateX(4px)}");
    css.certify_values = true;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.UncertifiedComputedValue, css.computeResolvedWithScratchForRender(.{ .tag = "body" }, &.{}, null, .{}, a, a));
    const ordinary = try css.computeResolvedWithScratchForRender(.{ .tag = "aside" }, &.{}, null, .{}, a, a);
    try std.testing.expect(!ordinary.style.transform.?.identity_context);
    try std.testing.expectEqual([2]i64{ 4, 0 }, try ordinary.style.transform.?.boundaryShift(null, 100, 40));
}

test "deferred wide block preserves actual resolved pigment without exposing placeholder paint" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".base{--line:lab(70.687% -23.6078 -45.9483);--bg:lab(80.3307% -20.2945 -31.385)}" ++
        ".row{display:block;border-style:none none none solid;border-width:0 0 0 2px;border-color:var(--line);background-color:color-mix(in oklab,var(--bg) 15%,transparent)}";
    const target = Element{ .tag = "span", .classes = &.{"row"} };
    const program = try parse(css);
    const base = try program.computeResolved(.{ .tag = "div", .classes = &.{"base"} }, &.{}, null, .{}, a);
    try std.testing.expectError(error.UncertifiedComputedValue, program.computeResolved(target, &.{.{ .tag = "div", .classes = &.{"base"} }}, null, base, a));
    const result = try program.computeWideBlock(target, &.{.{ .tag = "div", .classes = &.{"base"} }}, null, base, a, a);
    try std.testing.expectEqual(@as(u32, 2), result.geometry.style.borders.?.get(.left).width);
    try std.testing.expectEqual(@as(f64, 1), result.ink.borders[3].?.alpha);
    try std.testing.expectEqual(ColorCSSOM.WideInk.ColorSpace.lab, result.ink.borders[3].?.space);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), result.ink.background.?.alpha, 1e-15);
    try std.testing.expectEqual(ColorCSSOM.WideInk.ColorSpace.oklab, result.ink.background.?.space);
    const token: Element = .{ .tag = "span" };
    const child = try program.computeResolved(token, &.{target}, "color:blue", result.geometry, a);
    try std.testing.expectEqual(@as(u5, 0), child.wide_color_omissions);
    try std.testing.expect(child.style.background_color == null);
    for ([_][]const u8{
        "background-color:inherit",
        "background-color:var(--missing, inherit)",
        "border-left:2px solid red; border-left-color:inherit",
        "border:inherit",
    }) |bad| try std.testing.expectError(error.UncertifiedComputedValue, program.computeResolved(token, &.{target}, bad, result.geometry, a));
    try std.testing.expectError(error.UnsupportedValue, program.computeWideBlock(target, &.{.{ .tag = "div", .classes = &.{"base"} }}, "border-color:red", base, a, a));
    const override_css = css ++ ".row { border-left-color: red!important }";
    const override = try parse(override_css);
    const override_parent = try override.computeResolved(.{ .tag = "div", .classes = &.{"base"} }, &.{}, null, .{}, a);
    try std.testing.expectError(error.UnsupportedValue, override.computeWideBlock(target, &.{.{ .tag = "div", .classes = &.{"base"} }}, null, override_parent, a, a));
    const low_alpha_css = css ++ ".base{--line:lab(70.687% -23.6078 -45.9483 / .5)}";
    const low_alpha = try parse(low_alpha_css);
    const low_parent = try low_alpha.computeResolved(.{ .tag = "div", .classes = &.{"base"} }, &.{}, null, .{}, a);
    try std.testing.expectError(error.UncertifiedComputedValue, low_alpha.computeWideBlock(target, &.{.{ .tag = "div", .classes = &.{"base"} }}, null, low_parent, a, a));
}

test "source font shorthand provenance is inherited and is not a slant style" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p = try parse("main.reset{font:inherit} em.reset{font:inherit} .not-this{font-weight:700} em{font-size:14px}");
    const parent: Element = .{ .tag = "main" };
    const em: Element = .{ .tag = "em" };
    const base = try p.computeResolved(parent, &.{}, null, .{}, a);
    try std.testing.expect(!(try p.computeResolved(em, &.{parent}, null, base, a)).author_font_reset_in_chain);
    try std.testing.expect(!(try p.computeResolved(em, &.{parent}, "font-weight:400", base, a)).author_font_reset_in_chain);
    try std.testing.expect((try p.computeResolved(em, &.{parent}, "font:inherit", base, a)).author_font_reset_in_chain);
    try std.testing.expect((try p.computeResolved(.{ .tag = "em", .classes = &.{"reset"} }, &.{parent}, null, base, a)).author_font_reset_in_chain);
    const reset = try p.computeResolved(.{ .tag = "main", .classes = &.{"reset"} }, &.{}, null, .{}, a);
    try std.testing.expect((try p.computeResolved(em, &.{parent}, null, reset, a)).author_font_reset_in_chain);
}

test "resolved exterior pair preserves signed geometry and independent winner" {
    var sheet = try parse("div{--zero:0 0 #0000;--stack:0 16px 32px -16px rgba(0,0,0,.1),0 0 0 1px rgba(0,0,0,.1);box-shadow:var(--zero),var(--zero),var(--stack)} span{--stack:0 0 0 1px red,0 16px 32px -16px black;box-shadow:var(--stack)}");
    sheet.certify_values = true;
    const style = try sheet.compute(.{ .tag = "div" });
    const pair = style.box_shadow.?.exterior_pair;
    try std.testing.expectEqual(@as(i32, -16), pair[0].spread);
    try std.testing.expectEqual(@as(i32, 16), pair[0].y);
    try std.testing.expectEqual(@as(u32, 32), pair[0].blur);
    try std.testing.expectEqual(@as(i32, 1), pair[1].spread);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.compute(.{ .tag = "span" }));
}

test "linked passive selection retains typed rule identity and never cascades into normal element paint" {
    const a = std.testing.allocator;
    const program = try a.create(Program);
    defer a.destroy(program);
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    const source =
        "p{color:#010203}p::selection{color:red!important;background-color:var(--selection)}" ++
        "p,p::selection{color:blue}";
    try std.testing.expectError(error.UnsupportedSelector, parseInto(source, .container_certified_linked_synthesis, program));
    try parseCertifiedCaptureFor(source, program, scratch.allocator(), null, .container_certified_linked_highlights);
    try std.testing.expect(program.has_selection and !program.has_generated);
    try std.testing.expectEqual(@as(usize, 3), program.count);
    const selection_rule = program.ruleView()[1];
    try std.testing.expectEqual(GeneratedTarget.selection, program.selectorView()[selection_rule.selectors.start].generated.?);
    try std.testing.expectEqualStrings("p::selection", source[selection_rule.source_offset .. selection_rule.source_offset + 12]);
    const mixed_rule = program.ruleView()[2];
    try std.testing.expect(program.selectorView()[mixed_rule.selectors.start].generated == null);
    try std.testing.expectEqual(GeneratedTarget.selection, program.selectorView()[mixed_rule.selectors.start + 1].generated.?);
    const paragraph: Element = .{ .tag = "p" };
    try std.testing.expectEqual(Color{ .r = 0, .g = 0, .b = 255 }, (try program.computeResolved(paragraph, &.{}, null, .{}, scratch.allocator())).style.color.?);
    try std.testing.expectError(error.UnsupportedSelector, program.computeGeneratedWithScratch(.selection, paragraph, &.{}, .{}, scratch.allocator(), scratch.allocator()));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("p:selection{color:red}", .container_certified_linked_highlights, program));
    try std.testing.expectError(error.UnsupportedProperty, parseInto("p::selection{width:45px}", .container_certified_linked_highlights, program));
}

test "file selector is retained as native type-owned pseudo and cannot enter normal element paint or generated DOM" {
    const a = std.testing.allocator;
    var mem: std.heap.ArenaAllocator = .init(a);
    defer mem.deinit();
    const sheet = try a.create(Program);
    defer a.destroy(sheet);
    const css = "input{color:blue}::file-selector-button{color:red;box-sizing:border-box}p,p::file-selector-button{color:green}";
    try std.testing.expectError(error.UnsupportedSelector, parseInto(css, .container_certified_linked_vectors, sheet));
    try parseCertifiedCaptureFor(css, sheet, mem.allocator(), null, .container_certified_linked_file_pseudo);
    try std.testing.expect(sheet.has_file_selector_button and !sheet.has_generated);
    try std.testing.expectEqual(@as(usize, 3), sheet.count);
    const rule = sheet.ruleView()[1];
    try std.testing.expectEqual(GeneratedTarget.file_selector_button, sheet.selectorView()[rule.selectors.start].generated.?);
    try std.testing.expectEqualStrings("::file-selector-button", css[rule.source_offset..][0..22]);
    const element: Element = .{ .tag = "input" };
    const normal = try sheet.computeResolved(element, &.{}, null, .{}, mem.allocator());
    try std.testing.expectEqual(Color{ .r = 0, .g = 0, .b = 255 }, normal.style.color.?);
    try std.testing.expectError(error.UnsupportedSelector, sheet.computeGeneratedWithScratch(.file_selector_button, element, &.{}, normal, mem.allocator(), mem.allocator()));
}

test "CSS dimension functions reach native width height margin padding inset and line height cascade" {
    const sheet = try parse("p{width:hypot(24px,32px);height:calc(12px + 4px * exp(0));margin-left:rem(-7px,4px);padding-top:abs(-9px);position:relative;left:calc(5px * sin(90deg));line-height:calc(pow(3,2) * 2px)}");
    const a = std.testing.allocator;
    const r = try sheet.computeResolved(.{ .tag = "p" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(@as(u32, 40), r.style.width.?.px);
    try std.testing.expectEqual(@as(u32, 16), r.style.height.?.px);
    try std.testing.expectEqual(@as(i32, -3), r.style.margin_left.?.px);
    try std.testing.expectEqual(@as(u32, 9), r.style.padding_top.?.px);
    try std.testing.expectEqual(5.0, r.style.left.?.length_percentage.px);
    try std.testing.expectEqual(18.0, r.style.line_height.?.px);
}

test "contained generated exterior only observes the winning noninteractive zero-opacity phase" {
    const a = std.testing.allocator;
    var sheet = try parse("div{--ring:0 0 #0000;--effect:0 25px 50px -12px rgba(0,0,0,.25)}" ++
        "div::before{content:'';position:absolute;pointer-events:none;opacity:0;" ++
        "box-shadow:var(--ring),var(--ring),var(--effect)}" ++
        ".reveal::before{opacity:1}.hits::before{pointer-events:auto}.static::before{position:static}");
    sheet.certify_values = true;
    var source: Element = .{ .tag = "div" };
    const base = try sheet.computeResolved(source, &.{}, null, .{}, a);
    defer a.free(base.custom);
    defer a.free(base.custom_storage);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeGeneratedWithScratch(.before, source, &.{}, base, a, a));
    source.inspect_owned_contained_paint_geometry = true;
    const pseudo = try sheet.computeGeneratedWithScratch(.before, source, &.{}, base, a, a);
    try std.testing.expect(pseudo.style.box_shadow.? == .observed_clipped_exterior);
    try std.testing.expectEqual(@as(u8, 4), pseudo.style.box_shadow.?.observed_clipped_exterior.live_source_mask);
    try std.testing.expectEqual(@as(?f64, 0), pseudo.style.opacity);
    for ([_][]const u8{ "reveal", "hits", "static" }) |name| {
        source.classes = &.{name};
        try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeGeneratedWithScratch(.before, source, &.{}, base, a, a));
    }
}

test "contained generated ramp keeps straight alpha and does not become ordinary paint" {
    var sheet = try parse("div{--stops:transparent , hsla(0,0%,100%,.1) , transparent }" ++
        "div::before{content:'';position:absolute;pointer-events:none;transform:translateX(-100%);" ++
        "background-image:linear-gradient(to right,var(--stops))}");
    sheet.certify_values = true;
    const a = std.testing.allocator;
    var source: Element = .{ .tag = "div" };
    const base = try sheet.computeResolved(source, &.{}, null, .{}, a);
    defer a.free(base.custom);
    defer a.free(base.custom_storage);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeGeneratedWithScratch(.before, source, &.{}, base, a, a));
    source.inspect_owned_contained_paint_geometry = true;
    const pseudo = try sheet.computeGeneratedWithScratch(.before, source, &.{}, base, a, a);
    try std.testing.expectEqual(@as(f64, 0.1), pseudo.style.background_image.?.horizontal.observed_ramp.middle_alpha);
    try std.testing.expectEqual(@as(f64, -100), pseudo.style.transform.?.x.percent);
}

test "closed archive observations do not widen ordinary shadow or transform paint" {
    const a = std.testing.allocator;
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    var sheet = try parse(
        ".ring { box-shadow:var(--slots) }" ++
            ".ring { --slots:0 0 #0000, 0 0 0 1px rgba(0,0,0,.1) }",
    );
    sheet.certify_values = true;
    var el: Element = .{ .tag = "div", .classes = &.{"ring"} };
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(el, &.{}, null, .{}, alloc));
    el.inspect_archive_sparse_ring = true;
    const captured = try sheet.computeResolved(el, &.{}, null, .{}, alloc);
    try std.testing.expectEqual(@as(u8, 2), captured.style.box_shadow.?.exterior.source_slots);
    try std.testing.expectEqual(@as(u8, 2), captured.style.box_shadow.?.exterior.live_source_mask);
}

test "single-value gap rules cascade across shared shorthand and both actual longhands" {
    const css = "div { --a: 10px solid blue; rule: var(--a); row-rule: 6px solid red; column-rule-width: 8px; rule-overlap:column-over-row; }";
    const s = try (try parse(css)).compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?u32, 8), s.column_rule_width);
    try std.testing.expectEqual(@as(?u32, 6), s.row_rule_width);
    try std.testing.expectEqual(@as(?BorderStyle, .solid), s.row_rule_style);
    try std.testing.expectEqual(@as(?GapRuleOrder, .column_over_row), s.rule_overlap);
    try std.testing.expectEqual(Color{ .r = 255, .g = 0, .b = 0 }, s.row_rule_color.?.color.rgb);
    try std.testing.expectEqual(Color{ .r = 0, .g = 0, .b = 255 }, s.column_rule_color.?.color.rgb);
    const restored = try (try parse("div{rule: 2px solid blue;rule-style:none;row-rule:initial}")).compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?u32, 2), restored.column_rule_width);
    try std.testing.expectEqual(@as(?u32, 3), restored.row_rule_width);
    try std.testing.expectEqual(@as(?BorderStyle, .none), restored.column_rule_style);
    try std.testing.expectEqual(@as(?BorderStyle, .none), restored.row_rule_style);
}

test "independent linked literal font synthesis is inherited and the document host arm is inert" {
    const backing = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(backing);
    defer arena.deinit();
    const a = arena.allocator();
    const program = try backing.create(Program);
    defer backing.destroy(program);
    const src = "html,:host{font-synthesis:none}:host{font-synthesis:weight style small-caps}" ++
        "section{font-synthesis-weight:auto!important}em{font-synthesis:inherit}" ++
        "i{font-synthesis:initial}b{font-synthesis:weight}";
    try std.testing.expectError(error.UnsupportedProperty, parseInto(src, .container_certified_linked, program));
    try parseInto(src, .container_certified_linked_synthesis, program);
    const html: Element = .{ .tag = "html", .root = true };
    const main: Element = .{ .tag = "main" };
    const section: Element = .{ .tag = "section" };
    const root = try program.computeResolvedWithScratchForRender(html, &.{}, null, .{}, a, backing);
    try std.testing.expectEqual(FontSynthesis.Policy.disabled, root.style.authoredSynthesis().?);
    const first = try program.computeResolvedWithScratchForRender(main, &.{html}, null, root, a, backing);
    try std.testing.expectEqual(FontSynthesis.Policy.disabled, first.style.authoredSynthesis().?);
    const second = try program.computeResolvedWithScratchForRender(section, &.{ main, html }, "font-synthesis-weight:none", first, a, backing);
    const partial: FontSynthesis.Policy = .{ .weight = .auto, .style = .none, .small_caps = .none };
    try std.testing.expectEqual(partial, second.style.authoredSynthesis().?);
    const sub = try program.computeResolvedWithScratchForRender(.{ .tag = "em" }, &.{ section, main, html }, null, second, a, backing);
    try std.testing.expectEqual(partial, sub.style.authoredSynthesis().?);
    const reset = try program.computeResolvedWithScratchForRender(.{ .tag = "i" }, &.{html}, null, root, a, backing);
    try std.testing.expectEqual(FontSynthesis.Policy{}, reset.style.authoredSynthesis().?);
    const scoped = try program.computeResolvedWithScratchForRender(.{ .tag = "b" }, &.{html}, null, root, a, backing);
    try std.testing.expectEqual(partial, scoped.style.authoredSynthesis().?);
    const unowned = try program.computeResolvedWithScratchForRender(.{ .tag = "aside" }, &.{}, null, .{}, a, backing);
    try std.testing.expectEqual(@as(?FontSynthesis.Policy, null), unowned.style.authoredSynthesis());
}

test "the actual winning foreground retains independent fractional alpha; overrides and inheritance do not mint paint" {
    // Computed custom properties borrow this transaction's storage.
    var proof_storage = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer proof_storage.deinit();
    const a = proof_storage.allocator();
    const program = try a.create(Program);
    defer a.destroy(program);
    try parseInto(
        ".copy{--tone:white;color:color-mix(in oklab,var(--tone) 50%,transparent);background-color:#0000}.override{color:#000!important}.inherit{color:inherit!important}",
        .inline_only,
        program,
    );
    const copy = try program.computeExplicitWideForeground(.{ .tag = "button", .classes = &.{"copy"} }, &.{}, null, .{}, a, a);
    try std.testing.expectEqual(ColorCSSOM.WideInk.ColorSpace.oklab, copy.foreground.space);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), copy.foreground.alpha, 1e-8);
    try std.testing.expect(copy.geometry.style.color == null and copy.no_background_ink);
    try std.testing.expectEqual(@as(?Color, .{ .r = 0, .g = 0, .b = 0, .a = 0 }), copy.geometry.style.background_color);
    const button: Element = .{ .tag = "button", .classes = &.{"copy"} };
    const nearly = try program.computeExplicitWideForeground(button, &.{}, "background-color:rgb(0 0 0 / .001)", .{}, a, a);
    try std.testing.expect(!nearly.no_background_ink and nearly.geometry.style.background_color.?.a == 0);
    const red = try program.computeExplicitWideForeground(button, &.{}, "background-color:red!important", .{}, a, a);
    try std.testing.expect(!red.no_background_ink);
    const transparent_red = try program.computeExplicitWideForeground(button, &.{}, "background-color:#ff000000", .{}, a, a);
    try std.testing.expect(transparent_red.no_background_ink);
    const text = try program.computeExplicitWideForeground(.{ .tag = "span" }, &.{}, "color:lab(72% 4 -8)", .{}, a, a);
    try std.testing.expectEqual(ColorCSSOM.WideInk.ColorSpace.lab, text.foreground.space);
    try std.testing.expectEqual(@as(f64, 1), text.foreground.alpha);
    try std.testing.expectError(error.UnsupportedValue, program.computeExplicitWideForeground(.{ .tag = "button", .classes = &.{ "copy", "override" } }, &.{}, null, .{}, a, a));
    try std.testing.expectError(error.UnsupportedValue, program.computeExplicitWideForeground(.{ .tag = "button", .classes = &.{ "copy", "inherit" } }, &.{}, null, .{}, a, a));
}

test "the actual winning foreground retains direct inline or var Lab with real priority" {
    var memory = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    const sheet = try a.create(Program);
    try parseInto(".override{color:#000!important}.token{--t:oklab(.7 .01 -.02 /.4);color:var(--t)}", .inline_only, sheet);
    const plain: Element = .{ .tag = "span" };
    const higher: Element = .{ .tag = "span", .classes = &.{"override"} };
    const token: Element = .{ .tag = "span", .classes = &.{"token"} };
    const winner = try sheet.computeExplicitWideForeground(plain, &.{}, "color:lab(72% 4 -8)!important;color:red", .{}, a, a);
    try std.testing.expectEqual(ColorCSSOM.WideInk.ColorSpace.lab, winner.foreground.space);
    try std.testing.expectApproxEqAbs(@as(f64, 72), winner.foreground.components[0], 1e-10);
    const expanded = try sheet.computeExplicitWideForeground(token, &.{}, null, .{}, a, a);
    try std.testing.expectEqual(ColorCSSOM.WideInk.ColorSpace.oklab, expanded.foreground.space);
    try std.testing.expectApproxEqAbs(@as(f64, 0.4), expanded.foreground.alpha, 1e-9);
    try std.testing.expectError(error.UnsupportedValue, sheet.computeExplicitWideForeground(higher, &.{}, "color:lab(72% 4 -8)", .{}, a, a));
    try std.testing.expectError(error.UnsupportedValue, sheet.computeExplicitWideForeground(plain, &.{}, "color:lab(72% 4 -8);color:red!important", .{}, a, a));
    const ordinary = try sheet.computeResolved(plain, &.{}, "color:lab(72% 4 -8)", .{}, a);
    try std.testing.expect(ordinary.style.color != null);
}

test "independent authored shape mode consumes true parent and direct priority without vector side effects" {
    const a = std.testing.allocator;
    const sheet = try a.create(Program);
    defer a.destroy(sheet);
    var scratch: std.heap.ArenaAllocator = .init(a);
    defer scratch.deinit();
    const profile: SourceProfile = .container_certified_linked_shape_modes;
    const css = "svg{shape-rendering:crispEdges!important}svg path,svg circle{shape-rendering:geometricPrecision}" ++
        "svg circle.override{shape-rendering:optimizeSpeed!important}svg .inherit{shape-rendering:inherit}" ++
        "svg .reset{shape-rendering:initial}p::selection{background-color:red}";
    try std.testing.expectError(error.UnsupportedProperty, parseInto(css, .container_certified_linked_highlights, sheet));
    try parseCertifiedCaptureFor(css, sheet, scratch.allocator(), null, profile);
    try std.testing.expect(sheet.shapeRenderingEnabled() and !sheet.vectorHintsEnabled() and sheet.has_selection);
    try std.testing.expect(!profile.nativeInputParts() and !profile.vectorHints());
    for (0..5) |ordinal| try std.testing.expect(sheet.ruleOwnsVectorHint(ordinal));
    const svg: Element = .{ .tag = "svg" };
    const group: Element = .{ .tag = "g" };
    const circle: Element = .{ .tag = "circle" };
    const host = try sheet.vectorHintFor(svg, &.{}, null, .auto, .geometric_precision);
    try std.testing.expectEqual(SvgShapeRendering.crisp_edges, host);
    const inherited = try sheet.vectorHintFor(group, &.{svg}, null, host, null);
    try std.testing.expectEqual(SvgShapeRendering.crisp_edges, inherited);
    // A parent's !important does not beat this element's own declarations.
    try std.testing.expectEqual(SvgShapeRendering.geometric_precision, try sheet.vectorHintFor(circle, &.{ group, svg }, null, inherited, .crisp_edges));
    try std.testing.expectEqual(SvgShapeRendering.optimize_speed, try sheet.vectorHintFor(.{ .tag = "circle", .classes = &.{"override"} }, &.{svg}, "shape-rendering:crispEdges", host, null));
    try std.testing.expectEqual(SvgShapeRendering.geometric_precision, try sheet.vectorHintFor(.{ .tag = "circle", .classes = &.{"override"} }, &.{svg}, "shape-rendering:geometricPrecision!important", host, null));
    try std.testing.expectEqual(SvgShapeRendering.crisp_edges, try sheet.vectorHintFor(.{ .tag = "circle", .classes = &.{"inherit"} }, &.{svg}, null, host, null));
    try std.testing.expectEqual(SvgShapeRendering.auto, try sheet.vectorHintFor(.{ .tag = "circle", .classes = &.{"reset"} }, &.{svg}, null, host, null));
    try std.testing.expectError(error.UnsupportedValue, parseInto("li{display:list-item}", profile, sheet));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("::file-selector-button{color:red}", profile, sheet));
    try std.testing.expectError(error.UnsupportedProperty, parseInto("svg{shape-rendering:var(--mode)}", profile, sheet));
    try std.testing.expectError(error.UnsupportedValue, checkLinkedCaptureInlineFor("display:list-item", profile));
    try checkLinkedCaptureInlineFor("shape-rendering:crispEdges", profile);
}

test "no-file linked profile retains dormant pseudo alongside ordinary selectors without expanding widgets" {
    const a = std.testing.allocator;
    const p = try a.create(Program);
    defer a.destroy(p);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const s = arena.allocator();
    const base: SourceProfile = .container_certified_linked_no_file_owner;
    const stacked: SourceProfile = .container_certified_linked_shape_modes_no_file_owner;
    const css = "p, form input::file-selector-button{color:red!important}p{color:blue}" ++
        "::file-selector-button{box-sizing:border-box;border:0 solid;margin:0;padding:0}";
    try std.testing.expectError(error.UnsupportedSelector, parseInto(css, .container_certified_linked, p));
    try parseCertifiedCaptureFor(css, p, s, null, base);
    try std.testing.expect(!p.has_selection and !p.has_generated and p.has_file_selector_button);
    try std.testing.expect(!p.shapeRenderingEnabled() and !p.vectorHintsEnabled() and !base.nativeInputParts());
    const mixed = p.ruleView()[0];
    try std.testing.expect(p.selectorView()[mixed.selectors.start].generated == null);
    try std.testing.expectEqual(GeneratedTarget.file_selector_button, p.selectorView()[mixed.selectors.start + 1].generated.?);
    const para: Element = .{ .tag = "p" };
    const ordinary = try p.computeResolved(para, &.{}, null, .{}, s);
    try std.testing.expectEqual(Color{ .r = 255, .g = 0, .b = 0 }, ordinary.style.color.?);
    try std.testing.expectError(error.UnsupportedSelector, p.computeGeneratedWithScratch(.file_selector_button, .{ .tag = "input" }, &.{}, .{}, s, s));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("input::-webkit-file-upload-button{color:red}", base, p));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("input::-webkit-slider-thumb{color:red}", base, p));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("::selection{color:red}", base, p));
    try std.testing.expectError(error.UnsupportedValue, parseInto("li{display:list-item}", stacked, p));
    try parseCertifiedCaptureFor(css ++ "svg{shape-rendering:crispEdges}p::selection{color:blue}", p, s, null, stacked);
    try std.testing.expect(p.has_selection and p.has_file_selector_button and p.requiresNativeShapeRendering());
    try std.testing.expect(!p.vectorHintsEnabled() and !stacked.nativeInputParts());
}

test "independent ordinary list display preserves real layer winner and does not add native roles" {
    const a = std.testing.allocator;
    const p = try a.create(Program);
    defer a.destroy(p);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const s = arena.allocator();
    const plain = SourceProfile.container_certified_linked.withIndependentListDisplay();
    const combo = SourceProfile.container_certified_linked_shape_modes_no_file_owner.withIndependentListDisplay();
    try std.testing.expect(plain.independentListDisplay() and !plain.independentShapeRendering());
    try std.testing.expect(!plain.vectorHints() and !plain.nativeInputParts() and !plain.independentNoFileOwner() and !plain.independentPassiveHighlights());
    try std.testing.expect(combo.independentListDisplay() and combo.independentNoFileOwner() and combo.independentPassiveHighlights());
    try std.testing.expect(!combo.vectorHints() and !combo.nativeInputParts());
    const base = "summary{display:list-item}";
    const utilities = ".flex{display:flex}.list-none{list-style-type:none}";
    const marks = [_]RuleLayer{ .{ .offset = 0, .rank = 0 }, .{ .offset = base.len, .rank = 1 }, .{ .offset = base.len + ".flex{display:flex}".len, .rank = 1 } };
    const css = base ++ utilities;
    try std.testing.expectError(error.UnsupportedValue, parseInto(css, .container_certified_linked, p));
    try parseCertifiedCaptureFor(css, p, s, &marks, plain);
    try std.testing.expect(p.usesIndependentListDisplay() and p.ruleDeclaresOrdinaryListDisplay(0));
    try std.testing.expect(!p.ruleDeclaresOrdinaryListDisplay(1) and !p.requiresNativeShapeRendering());
    const details: Element = .{ .tag = "details" };
    const actual: Element = .{ .tag = "summary", .classes = &.{ "flex", "list-none" } };
    const naked: Element = .{ .tag = "summary" };
    const winner = try p.computeResolved(actual, &.{details}, null, .{}, s);
    try std.testing.expectEqual(Display.flex, winner.style.display.?);
    try std.testing.expectEqual(ListStyle.none, winner.style.list_style.?);
    // The authored type selector still applies to an ordinary second or
    // unrelated summary whose utility selector does not actually match.
    const active = try p.computeResolved(naked, &.{details}, null, .{}, s);
    try std.testing.expectEqual(Display.list_item, active.style.display.?);
    try std.testing.expect(active.style.list_style == null);
    try std.testing.expectEqual(Display.block, (try p.computeResolved(actual, &.{details}, "display:block", .{}, s)).style.display.?);
    const base_important = "summary{display:list-item!important}";
    const later_important = ".flex{display:flex!important}";
    const reverse = [_]RuleLayer{ .{ .offset = 0, .rank = 0 }, .{ .offset = base_important.len, .rank = 1 } };
    try parseCertifiedCaptureFor(base_important ++ later_important, p, s, &reverse, combo);
    try std.testing.expectEqual(Display.list_item, (try p.computeResolved(actual, &.{details}, null, .{}, s)).style.display.?);
    try std.testing.expect(p.requiresNativeShapeRendering() and !p.vectorHintsEnabled());
    try std.testing.expectError(error.UnsupportedValue, parseInto("summary{display:block flow-root list-item}", plain, p));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("summary::marker{content:'bullet'}", plain, p));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("details::details-content{display:block}", plain, p));
}

test "one dormant search terminal retains identity without authorizing generated paint or role siblings" {
    const a = std.testing.allocator;
    const p = try a.create(Program);
    defer a.destroy(p);
    const profile = SourceProfile.container_certified_linked_shape_file_list_display;
    const bare = "::-WeBkIt-SeArCh-DeCoRaTiOn{-webkit-appearance:none}";
    try std.testing.expectError(error.UnsupportedSelector, parseInto(bare, profile, p));
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(bare, .linked, p, .{ .search_decoration = true }));
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(bare, .container_certified_linked_passive_block_fit, p, .{ .search_decoration = true }));
    try parseIntoWithSelectorAuthority(bare ++ "::file-selector-button{box-sizing:border-box}summary{display:list-item}", profile, p, .{ .search_decoration = true });
    try std.testing.expectEqual(@as(usize, 3), p.count);
    try std.testing.expectEqual(GeneratedTarget.ua_search_decoration, p.selectorView()[p.ruleView()[0].selectors.start].generated.?);
    try std.testing.expect(p.has_independent_dormant_search_decoration and p.has_file_selector_button and !p.has_generated);
    try std.testing.expectEqual(NativeInputParts.Owner.file.bit(), p.native_input_required);
    try std.testing.expect(p.ruleDeclaresOrdinaryListDisplay(2));
    try std.testing.expectError(error.UnsupportedSelector, p.computeGeneratedWithScratch(.ua_search_decoration, .{ .tag = "input" }, &.{}, .{}, a, a));
    for ([_][]const u8{
        "::-webkit-search-cancel-button{appearance:none}",
        "::-webkit-search-results-decoration{appearance:none}",
        "::-webkit-slider-thumb{appearance:none}",
        "::-webkit-calendar-picker-indicator{appearance:none}",
        "input::-webkit-search-decoration{appearance:none}",
        "div,::-webkit-search-decoration{appearance:none}",
        "::-webkit-search-decoration(){appearance:none}",
    }) |rule| {
        try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(rule, profile, p, .{ .search_decoration = true }));
    }
    // A forgiving inner list follows the ordinary parser outcome, never
    // the standalone authority. Some accepted lists can match other arms.
    const forgiving = ":is(::-webkit-search-decoration,div){color:red}";
    if (parseInto(forgiving, profile, p)) |_| {
        try parseIntoWithSelectorAuthority(forgiving, profile, p, .{ .search_decoration = true });
        try std.testing.expect(!p.has_independent_dormant_search_decoration);
    } else |err| {
        try std.testing.expectError(err, parseIntoWithSelectorAuthority(forgiving, profile, p, .{ .search_decoration = true }));
    }
    try parseInto("main{color:red}", profile, p);
    try std.testing.expect(!p.has_independent_dormant_search_decoration);
}

test "typed dormant temporal reset keeps every concrete rule and its duplicate without painting" {
    const a = std.testing.allocator;
    const p = try a.create(Program);
    defer a.destroy(p);
    const profile = SourceProfile.container_certified_linked_shape_file_list_display;
    const original =
        "::-webkit-date-and-time-value{min-height:1lh;text-align:inherit}" ++
        "::-webkit-datetime-edit{display:inline-flex}" ++
        "::-webkit-datetime-edit-fields-wrapper{padding:0}" ++
        "::-webkit-datetime-edit{padding-block:0}" ++
        "::-webkit-datetime-edit-year-field{padding-block:0}" ++
        "::-webkit-datetime-edit-month-field{padding-block:0}" ++
        "::-webkit-datetime-edit-day-field{padding-block:0}" ++
        "::-webkit-datetime-edit-hour-field{padding-block:0}" ++
        "::-webkit-datetime-edit-minute-field{padding-block:0}" ++
        "::-webkit-datetime-edit-second-field{padding-block:0}" ++
        "::-webkit-datetime-edit-millisecond-field{padding-block:0}" ++
        "::-webkit-datetime-edit-meridiem-field{padding-block:0}" ++
        "::-webkit-calendar-picker-indicator{line-height:1}";
    const want = [_]NativeInputParts.TemporalReset{
        .ua_date_time_value, .ua_datetime_edit,   .ua_datetime_fields,      .ua_datetime_edit,
        .ua_datetime_year,   .ua_datetime_month,  .ua_datetime_day,         .ua_datetime_hour,
        .ua_datetime_minute, .ua_datetime_second, .ua_datetime_millisecond, .ua_datetime_meridiem,
        .ua_calendar_picker,
    };
    const separate_search = "::-webkit-search-decoration{-webkit-appearance:none}";
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(original, profile, p, .{ .search_decoration = true }));
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(separate_search, profile, p, .{ .temporal_reset = true }));
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(original, .linked, p, .{ .temporal_reset = true }));
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(original, .container_certified_linked_passive_block_fit, p, .{ .temporal_reset = true }));
    try parseIntoWithSelectorAuthority("div{color:#008000}" ++ original ++ separate_search ++ "::file-selector-button{box-sizing:border-box}summary{display:list-item}", profile, p, .{ .search_decoration = true, .temporal_reset = true });
    try std.testing.expectEqual(@as(usize, 17), p.count);
    for (want, 1..) |target, i| {
        try std.testing.expectEqual(target, p.dormantTemporalResetTarget(i).?);
        const direct: GeneratedTarget = p.selectorView()[p.ruleView()[i].selectors.start].generated.?;
        try std.testing.expectError(error.UnsupportedSelector, p.computeGeneratedWithScratch(direct, .{ .tag = "input" }, &.{}, .{}, a, a));
    }
    try std.testing.expectEqual(NativeInputParts.Owner.file.bit(), p.native_input_required);
    try std.testing.expect(p.has_independent_dormant_search_decoration and p.has_file_selector_button and !p.has_generated);
    try std.testing.expect(p.ruleDeclaresOrdinaryListDisplay(16));
    for ([_][]const u8{
        "::-webkit-datetime-edit-week-field{appearance:none}",
        "::-webkit-datetime-edit-text{appearance:none}",
        "::-webkit-inner-spin-button{appearance:none}",
        "::-webkit-search-cancel-button{appearance:none}",
        "::-webkit-slider-thumb{appearance:none}",
        "input::-webkit-datetime-edit{appearance:none}",
        "div,::-webkit-datetime-edit{appearance:none}",
        "::-webkit-datetime-edit(){appearance:none}",
    }) |rule| try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(rule, profile, p, .{ .temporal_reset = true }));
    try parseInto("div{color:#008000}", profile, p);
    try std.testing.expectEqual(@as(?NativeInputParts.TemporalReset, null), p.dormantTemporalResetTarget(0));
    try std.testing.expect(!p.has_independent_dormant_temporal_reset);
}

test "ordinary button type where retains both arms and zero specificity with exact decoded provenance" {
    const a = std.testing.allocator;
    const sheet = try a.create(Program);
    defer a.destroy(sheet);
    const profile = SourceProfile.container_certified_linked_shape_file_list_display;
    const raw = "button,input:where([type=button],[type=reset],[type=submit]){appearance:button}";
    const authority: CaptureSelectorAuthority = .{ .ordinary_button_type_where = true };
    try std.testing.expectError(error.UnsupportedSelector, parseInto(raw, profile, sheet));
    try parseIntoWithSelectorAuthority(raw, profile, sheet, authority);
    try std.testing.expect(sheet.ruleRetainsOrdinaryButtonTypeWhere(0));
    try std.testing.expect(!sheet.has_independent_dormant_search_decoration and !sheet.has_independent_dormant_temporal_reset);
    try std.testing.expect(!sheet.has_generated and sheet.native_input_required == 0);
    const span = sheet.ruleView()[0].selectors;
    try std.testing.expectEqual(@as(usize, 2), span.end - span.start);
    for (sheet.selectorView()[span.start..span.end]) |selector| try std.testing.expectEqual(@as(u32, 1), selector.rank);

    const bare_button: Element = .{ .tag = "button", .html_type_values = .folded };
    var input: Element = .{ .tag = "input", .attributes = &.{.{ .name = "type", .value = "RESET" }}, .html_type_values = .folded };
    try std.testing.expectEqual(@as(?Appearance, .button), (try sheet.compute(bare_button)).appearance);
    try std.testing.expectEqual(@as(?Appearance, .button), (try sheet.compute(input)).appearance);
    input.html_type_values = .exact;
    try std.testing.expectEqual(@as(?Appearance, null), (try sheet.compute(input)).appearance);
    input.html_type_values = .unknown;
    try std.testing.expectError(error.UnsupportedSelector, sheet.compute(input));
    input.html_type_values = .folded;
    input.attributes = &.{.{ .name = "type", .value = "submit" }};
    try parseIntoWithSelectorAuthority("input[type=submit]{appearance:none}" ++ raw, profile, sheet, authority);
    try std.testing.expectEqual(@as(?Appearance, .none), (try sheet.compute(input)).appearance);
    try parseIntoWithSelectorAuthority(raw ++ "button,input{appearance:none}", profile, sheet, authority);
    try std.testing.expectEqual(@as(?Appearance, .none), (try sheet.compute(input)).appearance);
    try std.testing.expectEqual(@as(?Appearance, .none), (try sheet.compute(bare_button)).appearance);

    // The author class is earlier but stronger than either provenance-
    // aware type arm. This is ordinary computed cascade, not CSSOM.
    try parseIntoWithSelectorAuthority(".author-control{appearance:none}" ++ raw, profile, sheet, authority);
    var classed_button = bare_button;
    classed_button.classes = &.{"author-control"};
    try std.testing.expectEqual(@as(?Appearance, .none), (try sheet.compute(classed_button)).appearance);
    input.classes = &.{"author-control"};
    try std.testing.expectEqual(@as(?Appearance, .none), (try sheet.compute(input)).appearance);
    input.classes = &.{};
    input.attributes = &.{.{ .name = "type", .value = "text" }};
    try std.testing.expectEqual(@as(?Appearance, null), (try sheet.compute(input)).appearance);
    try std.testing.expectEqual(@as(?Appearance, .button), (try sheet.compute(bare_button)).appearance);

    try parseIntoWithSelectorAuthority(raw, profile, sheet, authority);
    input.attributes = &.{.{ .name = "type", .value = " submit " }};
    try std.testing.expectEqual(@as(?Appearance, null), (try sheet.compute(input)).appearance);
    input.attributes = &.{};
    try std.testing.expectEqual(@as(?Appearance, null), (try sheet.compute(input)).appearance);
    for ([_][]const u8{
        "button:where([type=submit]){appearance:button}",
        "input:where([type=radio]){appearance:button}",
        "input:where([type=button],[type=radio]){appearance:button}",
        "input.special:where([type=submit]){appearance:button}",
        "::-webkit-search-cancel-button{appearance:none}",
        "::file-selector-button{appearance:button}",
    }) |css| {
        // Last rule's old independent file permission is not part of
        // ordinary matching: evaluate the base linked profile for it.
        try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(css, .container_certified_linked, sheet, authority));
    }
}

test "independent dormant spin pair retains exact terminals but never active generated paint" {
    const a = std.testing.allocator;
    const p = try a.create(Program);
    defer a.destroy(p);
    const profile = SourceProfile.container_certified_linked_shape_file_list_display;
    const spin = "::-webkit-inner-spin-button{height:auto}::-webkit-outer-spin-button{height:auto}";
    const rule = "button,input:where([type=button],[type=reset],[type=submit]){appearance:button}";
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(spin, profile, p, .{ .temporal_reset = true }));
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(spin, profile, p, .{ .search_decoration = true }));
    try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(spin, .container_certified_linked_passive_block_fit, p, .{ .spin_reset = true }));
    try parseIntoWithSelectorAuthority(rule ++ spin ++ "::file-selector-button{box-sizing:border-box}" ++
        "::-webkit-search-decoration{appearance:none}::-webkit-datetime-edit{display:inline-flex}", profile, p, .{
        .ordinary_button_type_where = true,
        .search_decoration = true,
        .temporal_reset = true,
        .spin_reset = true,
    });
    try std.testing.expect(p.ruleRetainsOrdinaryButtonTypeWhere(0));
    try std.testing.expect(p.has_independent_dormant_search_decoration and p.has_independent_dormant_temporal_reset and p.has_file_selector_button and !p.has_generated);
    try std.testing.expectEqual(NativeInputParts.Owner.file.bit(), p.native_input_required);
    try std.testing.expectEqual(NativeInputParts.SpinReset.ua_inner_spin, p.dormantSpinResetTarget(1).?);
    try std.testing.expectEqual(NativeInputParts.SpinReset.ua_outer_spin, p.dormantSpinResetTarget(2).?);
    try std.testing.expectEqual(NativeInputParts.temporal | NativeInputParts.Owner.number.bit(), NativeInputParts.required(GeneratedTarget.ua_inner_spin));
    for ([_]GeneratedTarget{ .ua_inner_spin, .ua_outer_spin }) |target|
        try std.testing.expectError(error.UnsupportedSelector, p.computeGeneratedWithScratch(target, .{ .tag = "input", .attributes = &.{.{ .name = "type", .value = "number" }} }, &.{}, .{}, a, a));

    for ([_][]const u8{
        "::-webkit-search-cancel-button{appearance:none}",
        "::-webkit-slider-thumb{appearance:none}",
        "::-webkit-datetime-edit-week-field{appearance:none}",
        "input::-webkit-inner-spin-button{height:auto}",
        "div,::-webkit-inner-spin-button{height:auto}",
        "::-webkit-inner-spin-button(){height:auto}",
    }) |unowned| try std.testing.expectError(error.UnsupportedSelector, parseIntoWithSelectorAuthority(unowned, profile, p, .{ .spin_reset = true }));
    try parseInto("div{color:#008000}", profile, p);
    try std.testing.expect(!p.has_independent_dormant_spin_reset and p.dormantSpinResetTarget(0) == null);
}

test "horizontal logical sizes and physical counterparts share the one true dimension cascade" {
    const sheet = try parse("main{writing-mode:horizontal-tb;direction:rtl;" ++
        "width:90px;inline-size:100px;min-inline-size:35px;max-width:75%;max-inline-size:80%}" ++
        "main{height:30px;block-size:40px;min-height:2px;min-block-size:5px;max-block-size:60px}" ++
        "#important{inline-size:55px!important;width:99px} .physical{width:62px}");
    const normal = try sheet.compute(.{ .tag = "main" });
    try std.testing.expectEqual(@as(?Width, .{ .px = 100 }), normal.width);
    try std.testing.expectEqual(@as(?Width, .{ .px = 35 }), normal.min_width);
    try std.testing.expectEqual(@as(?Width, .{ .percent = 80 }), normal.max_width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 40 }), normal.height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 5 }), normal.min_height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 60 }), normal.max_height);
    const important = try sheet.computeWithContext(.{ .tag = "main", .id = "important" }, &.{}, "width:57px");
    try std.testing.expectEqual(@as(?Width, .{ .px = 55 }), important.width);
    const physical = try sheet.compute(.{ .tag = "main", .classes = &.{"physical"} });
    try std.testing.expectEqual(@as(?Width, .{ .px = 62 }), physical.width);
}

test "logical sizes preserve vars, invalid declarations, inheritance and the late-axis refusal" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sheet = try parse("main{--x:37px;inline-size:var(--x);block-size:28px}" ++
        "div{writing-mode:inherit;inline-size:inherit;height:13px;block-size:-1px}");
    const parent = try sheet.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a);
    const child = try sheet.computeResolved(.{ .tag = "div" }, &.{.{ .tag = "main" }}, null, parent, a);
    try std.testing.expectEqual(@as(?Width, .{ .px = 37 }), child.style.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 13 }), child.style.height);
    try std.testing.expectError(error.UnsupportedValue, parse("main{inline-size:4px;writing-mode:vertical-rl}"));
    try std.testing.expectError(error.UnsupportedValue, parse("main{writing-mode:var(--m);inline-size:4px}"));
    try std.testing.expectError(error.UnsupportedValue, sheet.computeResolved(.{ .tag = "div" }, &.{}, "writing-mode:sideways-lr", parent, a));
}

test "ordinary word break is a separate inherited property, not an overflow alias" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sheet = try parse("main{word-break:break-all;overflow-wrap:normal}div{word-break:initial}span{--wb:break-word;word-break:var(--wb)}");
    const parent = try sheet.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a);
    const inherited = try sheet.computeResolved(.{ .tag = "p" }, &.{.{ .tag = "main" }}, null, parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .break_all), inherited.style.word_break);
    try std.testing.expectEqual(@as(?OverflowWrap, .normal), inherited.style.overflow_wrap);
    try std.testing.expectEqual(@as(?WordBreak, .normal), (try sheet.compute(.{ .tag = "div" })).word_break);
    const deferred = try sheet.computeResolved(.{ .tag = "span" }, &.{}, null, parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .break_word), deferred.style.word_break);
    try std.testing.expectError(error.UnsupportedValue, parse("div{word-break:keep-all}"));
}

pub fn declaresInlineWordBreak(raw: []const u8) bool {
    if (std.ascii.findIgnoreCase(raw, "word-break") == null) return false;
    var entries: DeclarationEntries = .{ .rest = raw };
    while ((entries.next() catch return true)) |declaration| {
        const pair = DeclarationEntry.split(declaration) catch return true;
        if (std.ascii.eqlIgnoreCase(pair.name, "word-break")) return true;
    }
    return false;
}

test "hosted SVG object fit contains through the ordinary cascade value" {
    try std.testing.expectEqual(ObjectFit.contain, try parseLonghand("object_fit", "contain"));
    try std.testing.expectEqual(ObjectFit.cover, try parseLonghand("object_fit", "cover"));
}

test "definite lh rlh bind to their winning document, parent or current metrics" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var sheet = try parse(
        ":root{width:2rlh;font-size:20px;line-height:1.5}" ++
            "section{font-size:50%;line-height:160%;height:2lh;max-width:2rlh}" ++
            "article{height:2lh;width:2rlh;font-size:calc(50% + .5lh + .5rlh);line-height:calc(25% + .5lh + .25rlh)}" ++
            "p{font:1lh/2rlh Ahem;width:1lh;height:2rlh}" ++
            "aside{font-size:10px;line-height:125%;min-height:1rlh;width:99px;width:-1lh!important}",
    );
    const html: Element = .{ .tag = "html", .root = true };
    const section: Element = .{ .tag = "section" };
    const article: Element = .{ .tag = "article" };
    var lease: InlineMathStore = .{ .allocator = memory };
    sheet.ordinary_inline_math_store = &lease;
    const doc_root = try sheet.computeResolved(html, &.{}, null, .{}, memory);
    try std.testing.expectEqual(@as(?f64, 30), lease.rootLinePx());
    try std.testing.expectEqual(@as(?Width, .{ .px = 60 }), doc_root.style.width);
    const parent = try sheet.computeResolved(section, &.{html}, null, doc_root, memory);
    try std.testing.expectEqual(@as(f64, 10), parent.font_px);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 16 }, parent.style.line_height.?);
    try std.testing.expectEqual(@as(?Height, .{ .px = 32 }), parent.style.height);
    try std.testing.expectEqual(@as(?Width, .{ .px = 60 }), parent.style.max_width);
    const child = try sheet.computeResolved(article, &.{ section, html }, null, parent, memory);
    try std.testing.expectEqual(@as(f64, 28), child.font_px); // 5 parent % + 8 parent lh + 15 root rlh
    try std.testing.expectEqual(LineHeight.Computed{ .px = 22.5 }, child.style.line_height.?); // 7 current % + 8 parent lh + 7.5 root rlh
    try std.testing.expectEqual(@as(?Height, .{ .px = 45 }), child.style.height);
    try std.testing.expectEqual(@as(?Width, .{ .px = 60 }), child.style.width);
    const shorthand = try sheet.computeResolved(.{ .tag = "p" }, &.{ article, section, html }, null, child, memory);
    try std.testing.expectEqual(@as(f64, 22.5), shorthand.font_px);
    try std.testing.expectEqual(LineHeight.Computed{ .px = 60 }, shorthand.style.line_height.?);
    try std.testing.expectEqual(@as(?Width, .{ .px = 60 }), shorthand.style.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 60 }), shorthand.style.height);
    const sibling = try sheet.computeResolved(.{ .tag = "aside" }, &.{html}, null, doc_root, memory);
    try std.testing.expectEqual(@as(?Width, .{ .px = 99 }), sibling.style.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 30 }), sibling.style.min_height);
}

test "definite line units leave box percentages at the containing inline basis" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var sheet = try parse(":root{line-height:40px}div{line-height:24px;--w:calc(25% + 1lh - .5rlh);width:var(--w)}");
    const html: Element = .{ .tag = "html", .root = true };
    const doc_root = try sheet.computeResolved(html, &.{}, null, .{}, memory);
    var subject: Element = .{ .tag = "div", .inspect_ordinary_inline_math = true };
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(subject, &.{html}, null, doc_root, memory));
    var lease: InlineMathStore = .{ .allocator = memory };
    sheet.ordinary_inline_math_store = &lease;
    _ = try sheet.computeResolved(html, &.{}, null, .{}, memory);
    const computed = try sheet.computeResolved(subject, &.{html}, null, doc_root, memory);
    try std.testing.expectEqual(font.LengthPercentage{ .px = 4, .percent = 25 }, lease.value(computed.style.width.?.ordinary_affine).?);
    subject.inspect_ordinary_inline_math = false;
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(subject, &.{html}, null, doc_root, memory));
    try std.testing.expectEqual(@as(usize, 1), lease.entries.items.len);
}

test "normal line metrics and root property cycles stay unproved, but definite zero is real" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var sheet = try parse("");
    var lease: InlineMathStore = .{ .allocator = memory };
    sheet.ordinary_inline_math_store = &lease;
    const html: Element = .{ .tag = "html", .root = true };
    for ([_][]const u8{
        "font-size:1lh;line-height:20px",
        "font-size:1rlh;line-height:20px",
        "line-height:1lh",
        "line-height:calc(1rlh + 1px)",
        "line-height:normal;width:1rlh",
    }) |raw| try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(html, &.{}, raw, .{}, memory));
    const unresolved = try sheet.computeResolved(html, &.{}, "line-height:normal", .{}, memory);
    const child: Element = .{ .tag = "div" };
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(child, &.{html}, "line-height:16px;width:1rlh", unresolved, memory));
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(child, &.{html}, "font-size:1lh;line-height:16px", unresolved, memory));
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(html, &.{}, "line-height:0px;width:1rlh", .{}, memory));
    try std.testing.expectEqual(@as(?f64, null), lease.rootLinePx());
    var zero_lease: InlineMathStore = .{ .allocator = memory };
    sheet.ordinary_inline_math_store = &zero_lease;
    const zero = try sheet.computeResolved(html, &.{}, "line-height:0px;width:1rlh", .{}, memory);
    try std.testing.expectEqual(@as(?f64, 0), zero_lease.rootLinePx());
    const width_zero = try sheet.computeResolved(child, &.{html}, "line-height:normal;width:1rlh", zero, memory);
    try std.testing.expectEqual(@as(?Width, .{ .px = 0 }), width_zero.style.width);
    const independent = try sheet.computeResolved(child, &.{html}, "height:calc(2rlh - 2rlh + 11px)", zero, memory);
    try std.testing.expectEqual(@as(?Height, .{ .px = 11 }), independent.style.height);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(html, &.{}, "height:calc(2rlh - 2rlh)", .{}, memory));
    const foreign = try sheet.computeResolved(.{ .tag = "div" }, &.{}, "line-height:38px", .{}, memory);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(child, &.{}, "width:1rlh", foreign, memory));
}

test "constant background tile reads the winning current line after font size" {
    const html: Element = .{ .tag = "html", .root = true };
    const leaf: Element = .{ .tag = "div" };
    const sheet = try parse("div{background-image:linear-gradient(green,green);background-size:100px 1lh;font-size:50px;line-height:2em}");
    const wanted = try sheet.computeWithContext(leaf, &.{html}, null);
    try std.testing.expectEqual(StaticBackground.UniformTile.Size{ .width = 100, .height = 100 }, wanted.background_size.?.horizontal.uniform_tile_size);
    try std.testing.expectEqual([4]u8{ 0, 128, 0, 255 }, wanted.background_image.?.horizontal.uniform_image);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeWithContext(leaf, &.{html}, "line-height:normal"));
    const overridden = try sheet.computeWithContext(leaf, &.{html}, "background-size:66px 44px");
    try std.testing.expectEqualStrings("66px 44px", overridden.background_size.?.raw);
}

test "borrowed actual root-only line lease cannot authorize affine containing geometry" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var lease: InlineMathStore = .{ .allocator = memory, .role = .line_root_only };
    var sheet = try parse(":root{line-height:28px}div{line-height:20px;width:.5rlh;height:1lh}");
    sheet.ordinary_inline_math_store = &lease;
    const html: Element = .{ .tag = "html", .root = true };
    const leaf: Element = .{ .tag = "div", .inspect_ordinary_inline_math = true };
    const real_root = try sheet.computeResolved(html, &.{}, null, .{}, memory);
    const actual = try sheet.computeResolved(leaf, &.{html}, null, real_root, memory);
    try std.testing.expectEqual(@as(?Width, .{ .px = 14 }), actual.style.width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 20 }), actual.style.height);
    try std.testing.expectError(error.UncertifiedComputedValue, sheet.computeResolved(leaf, &.{html}, "width:calc(25% + .5rlh)", real_root, memory));
    try std.testing.expectEqual(@as(usize, 0), lease.entries.items.len);
}

test {
    _ = @import("grid_shorthand_cascade_test.zig");
}

test "recovered ordinary CSS composes property proof without merging inline authority" {
    const a = std.testing.allocator;
    const program = try a.create(Program);
    defer a.destroy(program);
    const none = SourceProfile.forRecoveredProperties(.{ .size_containment = false, .passive_clip = false });
    const size = SourceProfile.forRecoveredProperties(.{ .size_containment = true, .passive_clip = false }).?;
    const clip = SourceProfile.forRecoveredProperties(.{ .size_containment = false, .passive_clip = true }).?;
    const both = SourceProfile.forRecoveredProperties(.{ .size_containment = true, .passive_clip = true }).?;
    try std.testing.expectEqual(@as(?SourceProfile, null), none);
    try std.testing.expectEqual(SourceProfile.initial_size_containment, size);
    try std.testing.expectEqual(SourceProfile.recovered_passive_clip, clip);
    try std.testing.expectEqual(SourceProfile.recovered_size_and_clip, both);
    try std.testing.expect(!size.retainsRecoveredPassiveClip() and clip.retainsRecoveredPassiveClip() and both.retainsRecoveredPassiveClip());
    try std.testing.expect(!both.certifiedLinked() and !both.linkedContainers());

    const sizes = "contain-intrinsic-size:37px 21px";
    const margin = "overflow-clip-margin:content-box 3px";
    try std.testing.expectError(error.UnsupportedProperty, parseInto("div{" ++ margin ++ "}", size, program));
    try std.testing.expectError(error.UnsupportedProperty, parseInto("div{" ++ sizes ++ "}", clip, program));
    try std.testing.expectError(error.UnsupportedProperty, parseInto("div{" ++ margin ++ "}", .inline_only, program));
    try parseInto("div{" ++ sizes ++ "}", size, program);
    try std.testing.expect(program.initialSizeContainedBlocks());
    const size_value = try program.compute(.{ .tag = "div" });
    try std.testing.expectEqual(@as(?u32, 37), size_value.contain_intrinsic_width.?.fallback_px);
    try std.testing.expectEqual(@as(?u32, 21), size_value.contain_intrinsic_height.?.fallback_px);
    try std.testing.expectEqual(@as(?PassiveClipMargin, null), size_value.overflow_clip_margin);

    try parseInto("div{" ++ margin ++ "}", clip, program);
    try std.testing.expect(!program.initialSizeContainedBlocks());
    const clip_value = try program.compute(.{ .tag = "div" });
    const expected_clip: ?PassiveClipMargin = .{ .box = .content_box, .pixels = 3 };
    try std.testing.expectEqual(expected_clip, clip_value.overflow_clip_margin);
    try std.testing.expect(clip_value.contain_intrinsic_width == null and clip_value.contain_intrinsic_height == null);

    try parseInto("div{" ++ sizes ++ ";" ++ margin ++ "}", both, program);
    try std.testing.expect(program.initialSizeContainedBlocks());
    const combined = try program.compute(.{ .tag = "div" });
    try std.testing.expectEqual(size_value.contain_intrinsic_width, combined.contain_intrinsic_width);
    try std.testing.expectEqual(size_value.contain_intrinsic_height, combined.contain_intrinsic_height);
    try std.testing.expectEqual(expected_clip, combined.overflow_clip_margin);
    try std.testing.expect(program.declaration_policy.forInline().passiveOverflowClip());
    try std.testing.expect(!program.declaration_policy.forInline().initialSizeContainment());
    try checkRecoveredPassiveClipInline(margin);
    try std.testing.expectError(error.UnsupportedProperty, checkRecoveredPassiveClipInline(sizes));
}

test "recovered boxless profile isolates literal DIV display from containment and capture" {
    const allocator = std.testing.allocator;
    const sheet = try allocator.create(Program);
    defer allocator.destroy(sheet);
    const original = "div{display: contents;position:fixed;right:0;background:red}";
    try std.testing.expect(recoveredPassiveBoxlessCandidate(original));
    try std.testing.expect(recoveredPassiveBoxlessCandidate("body>DIV.a { DISPLAY: CONTENTS !important }"));
    try std.testing.expect(!recoveredPassiveBoxlessCandidate("/* div{display:contents} */p{color:green}"));
    try std.testing.expect(!recoveredPassiveBoxlessCandidate("div{--sample:contents;display:block}"));
    try std.testing.expect(!recoveredPassiveBoxlessCandidate("div{display:contents;contain:size}"));
    try std.testing.expect(!recoveredPassiveBoxlessCandidate("div{display:contents;contain-intrinsic-size:4px}"));
    try std.testing.expect(!recoveredPassiveBoxlessCandidate("div{display:contents;content-visibility:auto}"));
    try parseInto(original, .recovered_size_and_boxless, sheet);
    const d = try sheet.compute(.{ .tag = "div" });
    try std.testing.expectEqual(Display.contents, d.display.?);
    try std.testing.expectEqual(Position.fixed, d.position.?);
    try std.testing.expectEqual(BackgroundClip.border_box, d.background_clip.?);
    try std.testing.expectEqual(@as(u8, 255), d.background_color.?.r);
    try std.testing.expect(!sheet.checked_capture_values and sheet.initialSizeContainedBlocks());
    try std.testing.expect(!SourceProfile.recovered_size_and_boxless.retainsRecoveredPassiveClip());
    try std.testing.expect(sheet.declaration_policy.forInline() == .legacy);
    try std.testing.expectEqual(SourceProfile.recovered_size_and_boxless, SourceProfile.forRecoveredProperties(.{
        .size_containment = true,
        .passive_clip = false,
        .passive_boxless = true,
    }).?);
    try std.testing.expectEqual(SourceProfile.recovered_size_and_clip, SourceProfile.forRecoveredProperties(.{
        .size_containment = true,
        .passive_clip = true,
        .passive_boxless = true,
    }).?);
    try std.testing.expectEqual(SourceProfile.recovered_passive_clip, SourceProfile.forRecoveredProperties(.{
        .size_containment = false,
        .passive_clip = true,
        .passive_boxless = true,
    }).?);
    try std.testing.expect(SourceProfile.forRecoveredProperties(.{
        .size_containment = false,
        .passive_clip = false,
        .passive_boxless = true,
    }) == null);
    try std.testing.expect(!recoveredPassiveBoxlessCandidate("div{display:contents;overflow-clip-margin:3px}"));
    try std.testing.expectError(error.UnsupportedProperty, parseInto("div{overflow-clip-margin:3px}", .recovered_size_and_boxless, sheet));
    try std.testing.expectError(error.UnsupportedValue, parseInto(original, .initial_size_containment, sheet));
    try std.testing.expectError(error.UnsupportedValue, parseInto(original, .inline_only, sheet));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("div,body{display:contents}", .recovered_size_and_boxless, sheet));
    try std.testing.expectError(error.UnsupportedSelector, parseInto("div::before{display:contents}", .recovered_size_and_boxless, sheet));
    try std.testing.expectError(error.UnsupportedProperty, parseInto("div{scale:1}", .recovered_size_and_boxless, sheet));
    try std.testing.expectError(error.UnsupportedProperty, parseInto("div{touch-action:none}", .recovered_size_and_boxless, sheet));
}

test "independent linked scale retains exact variable winners without otherwise escalating its profile" {
    const a = std.testing.allocator;
    const sheet = try a.create(Program);
    defer a.destroy(sheet);
    const profile: SourceProfile = .container_certified_linked_shape_file_list_display_fit;
    const scaled = ".scaled{--main-x:50%;--main-y:125%;scale:var(--main-x) var(--main-y)}";
    try std.testing.expectError(error.UnsupportedProperty, parseInto(scaled, profile, sheet));
    try std.testing.expectError(error.UnsupportedProperty, parseIntoWithCaptureAuthorities(scaled, .inline_only, sheet, .{}, .{ .independent_scale = true }));
    for ([_][]const u8{ "div{touch-action:none}", "div{scrollbar-width:thin}" }) |held|
        try std.testing.expectError(error.UnsupportedProperty, parseIntoWithCaptureAuthorities(held, profile, sheet, .{}, .{ .independent_scale = true }));
    try parseIntoWithCaptureAuthorities(scaled ++ ".identity{scale:var(--identity,100%)}" ++
        ".empty{scale:3;scale:var(--unavailable)}.invalid{--wrong:4px;scale:3;scale:var(--wrong)}" ++
        ".negative{scale:var(--reflection,-50%) 2}.depth{scale:50% 50% 125%}", profile, sheet, .{}, .{ .independent_scale = true });
    try std.testing.expect(sheet.has_author_scale);
    const cases = [_]struct { class: []const u8, expected: ?[3]f64 }{
        .{ .class = "scaled", .expected = .{ 0.5, 1.25, 1 } },
        .{ .class = "identity", .expected = .{ 1, 1, 1 } },
        .{ .class = "empty", .expected = null },
        .{ .class = "invalid", .expected = null },
        .{ .class = "negative", .expected = .{ -0.5, 2, 1 } },
        .{ .class = "depth", .expected = .{ 0.5, 0.5, 1.25 } },
    };
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    for (cases) |case| {
        const computed = try sheet.computeResolved(.{ .tag = "div", .classes = &.{case.class} }, &.{}, null, .{}, arena.allocator());
        const actual = computed.style.scale orelse return error.TestExpectedEqual;
        const expected: cssom_values.ScaleFactors = if (case.expected) |ratios| .{ .ratios = ratios } else .none;
        try std.testing.expectEqualDeep(expected, actual);
    }
}

test "word-break handles CSS-wide keywords, inline overrides, and variable fallbacks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sheet = try parse("main{word-break:break-all}" ++
        ".reset{word-break:initial}" ++
        ".keep{word-break:inherit}" ++
        ".unset{word-break:unset}" ++
        ".fallback{word-break:var(--missing,break-word)}" ++
        ".invalid{--bad:keep-all;word-break:normal;word-break:var(--bad)}");
    const parent = try sheet.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, a);
    try std.testing.expectEqual(@as(?WordBreak, .break_all), parent.style.word_break);
    const reset = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"reset"} }, &.{.{ .tag = "main" }}, null, parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .normal), reset.style.word_break);
    const keep = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"keep"} }, &.{.{ .tag = "main" }}, null, parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .break_all), keep.style.word_break);
    const unset = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"unset"} }, &.{.{ .tag = "main" }}, null, parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .break_all), unset.style.word_break);
    const inline_reset = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"keep"} }, &.{.{ .tag = "main" }}, "word-break:initial", parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .normal), inline_reset.style.word_break);
    const fallback = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"fallback"} }, &.{.{ .tag = "main" }}, null, parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .break_word), fallback.style.word_break);
    const invalid = try sheet.computeResolved(.{ .tag = "div", .classes = &.{"invalid"} }, &.{.{ .tag = "main" }}, null, parent, a);
    try std.testing.expectEqual(@as(?WordBreak, .break_all), invalid.style.word_break);
    try std.testing.expectError(error.UnsupportedValue, parse("div{word-break:revert}"));
    try std.testing.expectError(error.UnsupportedValue, parse("div{word-break:revert-layer}"));
    try std.testing.expectError(error.UnsupportedValue, parse("div{word-break:keep-all}"));
}

test "compact arena retains full horizontal logical sizing rule while inline_only enforces max_declarations" {
    const single_rule = "main{writing-mode:horizontal-tb;direction:rtl;" ++
        "width:90px;inline-size:100px;min-inline-size:35px;max-width:75%;max-inline-size:80%;" ++
        "height:30px;block-size:40px;min-height:2px;min-block-size:5px;max-block-size:60px}";
    try std.testing.expectError(error.DeclarationLimit, parse(single_rule));
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const program = try std.testing.allocator.create(Program);
    defer std.testing.allocator.destroy(program);
    try parseCompactIntoWithSelectorAuthority(single_rule, .linked, program, arena.allocator(), .{});
    const normal = (try program.computeResolved(.{ .tag = "main" }, &.{}, null, .{}, arena.allocator())).style;
    try std.testing.expectEqual(@as(?Width, .{ .px = 100 }), normal.width);
    try std.testing.expectEqual(@as(?Width, .{ .px = 35 }), normal.min_width);
    try std.testing.expectEqual(@as(?Width, .{ .percent = 80 }), normal.max_width);
    try std.testing.expectEqual(@as(?Height, .{ .px = 40 }), normal.height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 5 }), normal.min_height);
    try std.testing.expectEqual(@as(?Height, .{ .px = 60 }), normal.max_height);
}

test "bounded flex and alignment shorthands honor CSS-wide resets, important, and longhand precedence" {
    const sheet = try parse(".box{display:flex;flex-flow:row wrap;gap:12px 18px;place-content:center space-between}" ++
        ".override{gap:4px!important;row-gap:9px;flex-wrap:nowrap!important;justify-content:flex-end}" ++
        ".reset{gap:initial;flex-flow:unset;place-content:initial}");
    const base = try sheet.compute(.{ .tag = "div", .classes = &.{"box"} });
    try std.testing.expectEqual(Display.flex, base.display.?);
    try std.testing.expectEqual(FlexDirection.row, base.flex_direction.?);
    try std.testing.expectEqual(FlexWrap.wrap, base.flex_wrap.?);
    try std.testing.expectEqual(@as(?u32, 12), base.row_gap);
    try std.testing.expectEqual(@as(u32, 18), base.flexGridColumnGap());
    try std.testing.expectEqual(JustifyContent.center, base.align_content.?);
    try std.testing.expectEqual(JustifyContent.space_between, base.justify_content.?);
    const over = try sheet.compute(.{ .tag = "div", .classes = &.{ "box", "override" } });
    try std.testing.expectEqual(FlexWrap.nowrap, over.flex_wrap.?);
    try std.testing.expectEqual(@as(?u32, 4), over.row_gap);
    try std.testing.expectEqual(@as(u32, 4), over.flexGridColumnGap());
    try std.testing.expectEqual(JustifyContent.flex_end, over.justify_content.?);
    const reset = try sheet.compute(.{ .tag = "div", .classes = &.{ "box", "reset" } });
    try std.testing.expectEqual(FlexDirection.row, reset.flex_direction.?);
    try std.testing.expectEqual(FlexWrap.nowrap, reset.flex_wrap.?);
    try std.testing.expectEqual(@as(?u32, 0), reset.row_gap);
    try std.testing.expectEqual(@as(u32, 0), reset.flexGridColumnGap());
    try std.testing.expectEqual(JustifyContent.normal, reset.align_content.?);
    try std.testing.expectEqual(JustifyContent.normal, reset.justify_content.?);
}
