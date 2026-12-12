//! Specified declaration values. Paint support is deliberately a different
//! question. A valid but unrepresented grammar/resource case must stay
//! unsupported, never be turned into a CSSOM empty-style rejection.
const std = @import("std");
const BorderGrammar = @import("cssom_border_shorthand.zig");
const BorderSyntax = BorderGrammar.Owner(Serial, Fault);
const Flex = @import("flex_values.zig");
const Tokens = @import("visual_values.zig").Tokens;
const number = @import("font_length.zig").number;
const css_math = @import("css_math.zig");
const MathOp = css_math.Op;

pub const max_input = 1024;
pub const max_serialized = 256;
pub const Fault = error{ Invalid, Unsupported };
pub const Serial = struct {
    bytes: [max_serialized]u8 = undefined,
    len: usize = 0,
    pub fn slice(self: *const Serial) []const u8 {
        return self.bytes[0..self.len];
    }
    pub fn add(self: *Serial, s: []const u8) Fault!void {
        if (s.len > self.bytes.len - self.len) return error.Unsupported;
        @memcpy(self.bytes[self.len..][0..s.len], s);
        self.len += s.len;
    }
    pub fn num(self: *Serial, v: f64) Fault!void {
        var scratch: [96]u8 = undefined;
        if (!std.math.isFinite(v) or @abs(v) > 1e18) return error.Unsupported;
        const out = std.fmt.bufPrint(&scratch, "{d}", .{if (v == 0) @as(f64, 0) else v}) catch return error.Unsupported;
        try self.add(out);
    }
};
pub const Answer = union(enum) { valid: Serial, invalid, unsupported };

const overscroll_keywords = "auto contain none chain";

const Kind = enum {
    animation_range,
    custom_list,
    initial_letter,
    hyphen_limit,
    template_areas,
    transition_name,
    text_box_edge,
    text_box,
    white_space_shorthand,
    easing_list,
    animation_name,
    timeline_shorthand,
    dynamic_range_limit,
    position_try,
    css_image,
    filter_list,
    transform_list,
    sorted_flags,
    overflow_clip_margin,
    corner_radius,
    border_image,
    color_scheme,
    font_size_adjust,
    position,
    font_family,
    font_language,
    font_features,
    font_variations,
    font_palette,
    shadow,
    border_axis_color,
    border_axis_width,
    border_axis_style,
    border_short,
    font_alternates,
    scroll_spacing,
    overscroll,
    color_terms,
    hyphen_character,
    clip_rect,
    anchor_scope,
    text_decoration,
    logical_spacing,
    graphics_layer,
    ratio_value,
    size_pair,
    decoration_inset,
    translate,
    rotate,
    scale,
    contain,
    grid_flow,
    track_list,
    grid_template,
    table_spacing,
    margin_trim,
    custom_names,
    text_fit,
    text_size_adjust,
    counter_value,
    font_style,
    offset_rotate,
    motion_path,
    motion_offset,
    columns,
    column_length,
    positive_integer,
    page_name,
    shape_margin,
    column_rule_width,
    intrinsic_size,
    basic_shape,
    groups,
    time_list,
    scalar_list,
    legacy_line_clamp,
    text_overflow,
    opacity,
    snap_type,
    snap_align,
    object_fit,
    keyword_list,
    text_indent,
    text_wrap,
    tab_size,
    font_size,
    font_weight,
    flex_direction,
    flex_wrap,
    flex_flow,
    flex_factor,
    flex_basis,
    flex,
    integer,
    integer_auto,
    display,
    align_content,
    justify_content,
    align_items,
    justify_items,
    align_self,
    justify_self,
    place_content,
    place_items,
    place_self,
    gap_side,
    gap,
    length,
    offset,
    length_fit,
    margin,
    padding,
    inset,
    overflow,
    box,
    keyword,
};
const Property = struct { name: []const u8, kind: Kind, words: []const u8 = "" };
const blend_modes = "normal multiply screen overlay darken lighten color-dodge color-burn hard-light soft-light difference exclusion hue saturation color luminosity";
const properties = [_]Property{
    .{ .name = "scrollbar-color", .kind = .color_terms },
    .{ .name = "accent-color", .kind = .color_terms },
    .{ .name = "hyphenate-character", .kind = .hyphen_character },
    .{ .name = "caret-color", .kind = .color_terms },
    .{ .name = "anchor-scope", .kind = .anchor_scope },
    .{ .name = "anchor-name", .kind = .anchor_scope },
    .{ .name = "text-decoration", .kind = .text_decoration },
    .{ .name = "clip", .kind = .clip_rect },
    .{ .name = "font-variant-alternates", .kind = .font_alternates },
    .{ .name = "caret-animation", .kind = .keyword, .words = "auto manual" },
    .{ .name = "caret-shape", .kind = .keyword, .words = "auto bar block underscore" },
    .{ .name = "interactivity", .kind = .keyword, .words = "auto inert" },
    .{ .name = "interpolate-size", .kind = .keyword, .words = "allow-keywords numeric-only" },
    .{ .name = "block-step-align", .kind = .keyword, .words = "auto center start end" },
    .{ .name = "block-step-round", .kind = .keyword, .words = "up down nearest" },
    .{ .name = "position-try", .kind = .position_try },
    .{ .name = "position-try-fallbacks", .kind = .position_try },
    .{ .name = "dynamic-range-limit", .kind = .dynamic_range_limit },
    .{ .name = "position-try-order", .kind = .keyword, .words = "normal most-width most-height most-block-size most-inline-size" },
    .{ .name = "scroll-initial-target", .kind = .keyword, .words = "none nearest" },
    .{ .name = "continue", .kind = .keyword, .words = "normal discard collapse -webkit-legacy" },
    .{ .name = "text-combine-upright", .kind = .keyword, .words = "none all" },
    .{ .name = "color-adjust", .kind = .keyword, .words = "economy exact" },
    .{ .name = "white-space", .kind = .white_space_shorthand },
    .{ .name = "grid-lanes-pack", .kind = .keyword, .words = "normal dense" },
    .{ .name = "frame-sizing", .kind = .keyword, .words = "auto content-width content-height content-inline-size content-block-size" },
    .{ .name = "rule-overlap", .kind = .keyword, .words = "column-over-row row-over-column" },
    .{ .name = "animation", .kind = .timeline_shorthand },
    .{ .name = "transition", .kind = .timeline_shorthand },
    .{ .name = "animation-name", .kind = .animation_name },
    .{ .name = "animation-timing-function", .kind = .easing_list },
    .{ .name = "transition-timing-function", .kind = .easing_list },
    .{ .name = "overflow-clip-margin", .kind = .overflow_clip_margin },
    .{ .name = "-webkit-line-clamp", .kind = .legacy_line_clamp },
    .{ .name = "text-overflow", .kind = .text_overflow },
    .{ .name = "position-visibility", .kind = .sorted_flags, .words = "anchor-valid anchor-visible no-overflow" },
    .{ .name = "white-space-trim", .kind = .sorted_flags, .words = "discard-before discard-after discard-inner" },
    .{ .name = "grid-template-areas", .kind = .template_areas },
    .{ .name = "view-transition-name", .kind = .transition_name },
    .{ .name = "text-box-edge", .kind = .text_box_edge },
    .{ .name = "text-box", .kind = .text_box },
    .{ .name = "animation-range-start", .kind = .animation_range },
    .{ .name = "animation-range-end", .kind = .animation_range },
    .{ .name = "transition-property", .kind = .custom_list },
    .{ .name = "will-change", .kind = .custom_list },
    .{ .name = "initial-letter", .kind = .initial_letter },
    .{ .name = "hyphenate-limit-chars", .kind = .hyphen_limit },
    .{ .name = "hyphenate-limit-lines", .kind = .hyphen_limit },
    .{ .name = "content-visibility", .kind = .keyword, .words = "visible auto hidden" },
    .{ .name = "display-visibility", .kind = .keyword, .words = "normal none" },
    .{ .name = "image-orientation", .kind = .keyword, .words = "from-image none" },
    .{ .name = "image-rendering", .kind = .keyword, .words = "auto smooth high-quality crisp-edges pixelated -webkit-optimize-contrast" },
    .{ .name = "clip-rule", .kind = .keyword, .words = "nonzero evenodd" },
    .{ .name = "mask-mode", .kind = .keyword_list, .words = "alpha luminance match-source" },
    .{ .name = "mask-composite", .kind = .keyword_list, .words = "add subtract intersect exclude" },
    .{ .name = "mask-type", .kind = .keyword, .words = "alpha luminance" },
    .{ .name = "overlay", .kind = .keyword, .words = "none auto" },
    .{ .name = "ruby-align", .kind = .keyword, .words = "start center space-between space-around" },
    .{ .name = "ruby-merge", .kind = .keyword, .words = "separate merge auto" },
    .{ .name = "ruby-overhang", .kind = .keyword, .words = "auto spaces none" },
    .{ .name = "ruby-position", .kind = .keyword, .words = "over under inter-character" },
    .{ .name = "caption-side", .kind = .keyword, .words = "top bottom" },
    .{ .name = "all", .kind = .keyword, .words = "" },
    .{ .name = "scroll-axis-lock", .kind = .keyword, .words = "auto none" },
    .{ .name = "scroll-marker-group", .kind = .keyword },
    .{ .name = "scroll-target-group", .kind = .keyword, .words = "none auto" },
    .{ .name = "wrap-inside", .kind = .keyword, .words = "auto avoid" },
    .{ .name = "unicode-bidi", .kind = .keyword, .words = "normal embed isolate bidi-override isolate-override plaintext" },
    .{ .name = "color-scheme", .kind = .color_scheme },
    .{ .name = "font-size-adjust", .kind = .font_size_adjust },
    .{ .name = "border-image-width", .kind = .border_image },
    .{ .name = "border-image-outset", .kind = .border_image },
    .{ .name = "border-image-slice", .kind = .border_image },
    .{ .name = "border-image-repeat", .kind = .border_image },
    .{ .name = "border-radius", .kind = .corner_radius },
    .{ .name = "border-top-left-radius", .kind = .corner_radius },
    .{ .name = "border-top-right-radius", .kind = .corner_radius },
    .{ .name = "border-bottom-right-radius", .kind = .corner_radius },
    .{ .name = "border-bottom-left-radius", .kind = .corner_radius },
    .{ .name = "border-start-start-radius", .kind = .corner_radius },
    .{ .name = "border-start-end-radius", .kind = .corner_radius },
    .{ .name = "border-end-start-radius", .kind = .corner_radius },
    .{ .name = "border-end-end-radius", .kind = .corner_radius },
    .{ .name = "border-top-radius", .kind = .corner_radius },
    .{ .name = "border-bottom-radius", .kind = .corner_radius },
    .{ .name = "border-left-radius", .kind = .corner_radius },
    .{ .name = "border-right-radius", .kind = .corner_radius },
    .{ .name = "border-block-start-radius", .kind = .corner_radius },
    .{ .name = "border-block-end-radius", .kind = .corner_radius },
    .{ .name = "border-inline-start-radius", .kind = .corner_radius },
    .{ .name = "border-inline-end-radius", .kind = .corner_radius },
    .{ .name = "box-shadow", .kind = .shadow },
    .{ .name = "text-shadow", .kind = .shadow },
    .{ .name = "column-rule", .kind = .border_short },
    .{ .name = "outline", .kind = .border_short },
    .{ .name = "background-position", .kind = .position },
    .{ .name = "background-position-x", .kind = .position },
    .{ .name = "background-position-y", .kind = .position },
    .{ .name = "mask-position", .kind = .position },
    .{ .name = "offset-anchor", .kind = .position },
    .{ .name = "offset-position", .kind = .position },
    .{ .name = "offset-distance", .kind = .length },
    .{ .name = "offset-rotate", .kind = .offset_rotate },
    .{ .name = "font-style", .kind = .font_style },
    .{ .name = "object-position", .kind = .position },
    .{ .name = "perspective-origin", .kind = .position },
    .{ .name = "transform-origin", .kind = .position },
    .{ .name = "background-clip", .kind = .graphics_layer },
    .{ .name = "background-origin", .kind = .graphics_layer },
    .{ .name = "filter", .kind = .filter_list },
    .{ .name = "backdrop-filter", .kind = .filter_list },
    .{ .name = "background-image", .kind = .css_image },
    .{ .name = "border-image-source", .kind = .css_image },
    .{ .name = "background-size", .kind = .graphics_layer },
    .{ .name = "background-repeat", .kind = .graphics_layer },
    .{ .name = "mask-size", .kind = .graphics_layer },
    .{ .name = "mask-repeat", .kind = .graphics_layer },
    .{ .name = "mask-origin", .kind = .graphics_layer },
    .{ .name = "mask-clip", .kind = .graphics_layer },
    .{ .name = "aspect-ratio", .kind = .ratio_value },
    .{ .name = "size", .kind = .size_pair },
    .{ .name = "min-size", .kind = .size_pair },
    .{ .name = "max-size", .kind = .size_pair },
    .{ .name = "text-decoration-inset", .kind = .decoration_inset },
    .{ .name = "rotate", .kind = .rotate },
    .{ .name = "scale", .kind = .scale },
    .{ .name = "translate", .kind = .translate },
    .{ .name = "text-decoration-line", .kind = .groups },
    .{ .name = "text-decoration-skip-spaces", .kind = .groups },
    .{ .name = "text-underline-position", .kind = .groups },
    .{ .name = "text-emphasis-position", .kind = .groups },
    .{ .name = "text-decoration-style", .kind = .keyword, .words = "solid double dotted dashed wavy" },
    .{ .name = "text-decoration-skip-ink", .kind = .keyword, .words = "auto none all" },
    .{ .name = "baseline-source", .kind = .keyword, .words = "auto first last" },
    .{ .name = "alignment-baseline", .kind = .keyword, .words = "baseline text-bottom alphabetic ideographic middle central mathematical hanging text-top" },
    .{ .name = "dominant-baseline", .kind = .keyword, .words = "auto text-bottom alphabetic ideographic middle central mathematical hanging text-top" },
    .{ .name = "text-box-trim", .kind = .keyword, .words = "none trim-start trim-end trim-both" },
    .{ .name = "transform-box", .kind = .keyword, .words = "content-box border-box fill-box stroke-box view-box" },
    .{ .name = "color-interpolation-filters", .kind = .keyword, .words = "auto srgb linearrgb" },
    .{ .name = "transform", .kind = .transform_list },
    .{ .name = "-webkit-transform", .kind = .transform_list },
    .{ .name = "-webkit-perspective", .kind = .column_length },
    .{ .name = "perspective", .kind = .column_length },
    .{ .name = "text-underline-offset", .kind = .offset },
    .{ .name = "text-decoration-thickness", .kind = .offset },
    .{ .name = "baseline-shift", .kind = .offset },
    .{ .name = "inline-size", .kind = .length_fit },
    .{ .name = "block-size", .kind = .length_fit },
    .{ .name = "min-inline-size", .kind = .length_fit },
    .{ .name = "min-block-size", .kind = .length_fit },
    .{ .name = "max-inline-size", .kind = .length_fit },
    .{ .name = "max-block-size", .kind = .length_fit },
    .{ .name = "contain", .kind = .contain },
    .{ .name = "grid", .kind = .grid_template },
    .{ .name = "grid-template", .kind = .grid_template },
    .{ .name = "grid-auto-columns", .kind = .track_list },
    .{ .name = "grid-auto-rows", .kind = .track_list },
    .{ .name = "grid-template-columns", .kind = .track_list },
    .{ .name = "grid-template-rows", .kind = .track_list },
    .{ .name = "counter-increment", .kind = .counter_value },
    .{ .name = "counter-reset", .kind = .counter_value },
    .{ .name = "counter-set", .kind = .counter_value },
    .{ .name = "margin-trim", .kind = .margin_trim },
    .{ .name = "view-transition-class", .kind = .custom_names },
    .{ .name = "view-transition-group", .kind = .custom_names },
    .{ .name = "text-fit", .kind = .text_fit },
    .{ .name = "text-size-adjust", .kind = .text_size_adjust },
    .{ .name = "border-spacing", .kind = .table_spacing },
    .{ .name = "grid-auto-flow", .kind = .grid_flow },
    .{ .name = "columns", .kind = .columns },
    .{ .name = "column-width", .kind = .column_length },
    .{ .name = "column-height", .kind = .column_length },
    .{ .name = "column-count", .kind = .positive_integer, .words = "auto" },
    .{ .name = "orphans", .kind = .positive_integer },
    .{ .name = "widows", .kind = .positive_integer },
    .{ .name = "flex-line-count", .kind = .positive_integer },
    .{ .name = "reading-order", .kind = .integer },
    .{ .name = "page", .kind = .page_name },
    .{ .name = "shape-image-threshold", .kind = .opacity },
    .{ .name = "shape-margin", .kind = .shape_margin },
    .{ .name = "column-fill", .kind = .keyword, .words = "auto balance balance-all" },
    .{ .name = "column-wrap", .kind = .keyword, .words = "auto nowrap wrap" },
    .{ .name = "column-span", .kind = .positive_integer, .words = "auto none all" },
    .{ .name = "column-rule-style", .kind = .keyword, .words = "none hidden dotted dashed solid double groove ridge inset outset" },
    .{ .name = "column-rule-width", .kind = .column_rule_width },
    .{ .name = "contain-intrinsic-size", .kind = .intrinsic_size },
    .{ .name = "contain-intrinsic-width", .kind = .intrinsic_size },
    .{ .name = "contain-intrinsic-height", .kind = .intrinsic_size },
    .{ .name = "contain-intrinsic-inline-size", .kind = .intrinsic_size },
    .{ .name = "contain-intrinsic-block-size", .kind = .intrinsic_size },
    .{ .name = "clip-path", .kind = .basic_shape },
    .{ .name = "offset-path", .kind = .motion_path },
    .{ .name = "offset", .kind = .motion_offset },
    .{ .name = "object-view-box", .kind = .basic_shape },
    .{ .name = "shape-outside", .kind = .basic_shape },
    .{ .name = "background-blend-mode", .kind = .keyword_list, .words = blend_modes },
    .{ .name = "mix-blend-mode", .kind = .keyword, .words = blend_modes ++ " plus-darker plus-lighter" },
    .{ .name = "opacity", .kind = .opacity },
    .{ .name = "animation-delay", .kind = .time_list },
    .{ .name = "animation-duration", .kind = .time_list, .words = "auto" },
    .{ .name = "transition-delay", .kind = .time_list },
    .{ .name = "transition-duration", .kind = .time_list },
    .{ .name = "animation-direction", .kind = .keyword_list, .words = "normal reverse alternate alternate-reverse" },
    .{ .name = "animation-fill-mode", .kind = .keyword_list, .words = "none forwards backwards both" },
    .{ .name = "animation-composition", .kind = .keyword_list, .words = "replace add accumulate" },
    .{ .name = "animation-iteration-count", .kind = .scalar_list, .words = "infinite" },
    .{ .name = "transition-behavior", .kind = .keyword_list, .words = "normal allow-discrete" },
    .{ .name = "scroll-snap-type", .kind = .snap_type },
    .{ .name = "scroll-snap-align", .kind = .snap_align },
    .{ .name = "scroll-snap-stop", .kind = .keyword, .words = "normal always before" },
    .{ .name = "reading-flow", .kind = .keyword, .words = "normal source-order flex-visual flex-flow grid-rows grid-columns grid-order" },
    .{ .name = "font-family", .kind = .font_family },
    .{ .name = "font-language-override", .kind = .font_language },
    .{ .name = "font-feature-settings", .kind = .font_features },
    .{ .name = "font-variation-settings", .kind = .font_variations },
    .{ .name = "font-palette", .kind = .font_palette },
    .{ .name = "font-size", .kind = .font_size },
    .{ .name = "font-weight", .kind = .font_weight },
    .{ .name = "font-variant-numeric", .kind = .groups },
    .{ .name = "font-variant-ligatures", .kind = .groups },
    .{ .name = "font-variant-east-asian", .kind = .groups },
    .{ .name = "font-variant-caps", .kind = .keyword, .words = "normal small-caps all-small-caps petite-caps all-petite-caps unicase titling-caps" },
    .{ .name = "font-synthesis", .kind = .groups },
    .{ .name = "font-synthesis-weight", .kind = .keyword, .words = "auto none" },
    .{ .name = "font-synthesis-style", .kind = .keyword, .words = "auto none oblique-only" },
    .{ .name = "font-synthesis-small-caps", .kind = .keyword, .words = "auto none" },
    .{ .name = "font-synthesis-position", .kind = .keyword, .words = "auto none" },
    .{ .name = "text-transform", .kind = .groups },
    .{ .name = "text-autospace", .kind = .groups },
    .{ .name = "hanging-punctuation", .kind = .groups },
    .{ .name = "text-indent", .kind = .text_indent },
    .{ .name = "text-wrap", .kind = .text_wrap },
    .{ .name = "tab-size", .kind = .tab_size },
    .{ .name = "line-break", .kind = .keyword, .words = "auto loose normal strict anywhere" },
    .{ .name = "text-align-all", .kind = .keyword, .words = "start end left right center justify match-parent" },
    .{ .name = "text-group-align", .kind = .keyword, .words = "none start end left right center" },
    .{ .name = "text-spacing-trim", .kind = .keyword, .words = "normal auto space-all trim-both trim-all trim-start space-first" },
    .{ .name = "field-sizing", .kind = .keyword, .words = "fixed content" },
    .{ .name = "outline-style", .kind = .keyword, .words = "auto none dotted dashed solid double groove ridge inset outset" },
    .{ .name = "outline-width", .kind = .length },
    .{ .name = "outline-offset", .kind = .offset },
    .{ .name = "letter-spacing", .kind = .offset },
    .{ .name = "word-spacing", .kind = .offset },
    .{ .name = "backface-visibility", .kind = .keyword, .words = "visible hidden" },
    .{ .name = "transform-style", .kind = .keyword, .words = "flat preserve-3d" },
    .{ .name = "isolation", .kind = .keyword, .words = "auto isolate" },
    .{ .name = "table-layout", .kind = .keyword, .words = "auto fixed" },
    .{ .name = "border-collapse", .kind = .keyword, .words = "separate collapse" },
    .{ .name = "empty-cells", .kind = .keyword, .words = "show hide" },
    .{ .name = "list-style-position", .kind = .keyword, .words = "inside outside" },
    .{ .name = "vertical-align", .kind = .offset },
    .{ .name = "background-attachment", .kind = .keyword_list, .words = "scroll fixed local" },
    .{ .name = "box-decoration-break", .kind = .keyword, .words = "slice clone" },
    .{ .name = "overflow-clip-margin", .kind = .length },
    .{ .name = "line-height", .kind = .tab_size },
    .{ .name = "break-inside", .kind = .keyword, .words = "auto avoid avoid-page avoid-column avoid-region" },
    .{ .name = "break-before", .kind = .keyword, .words = "auto avoid avoid-page page left right recto verso avoid-column column avoid-region region always all" },
    .{ .name = "break-after", .kind = .keyword, .words = "auto avoid avoid-page page left right recto verso avoid-column column avoid-region region always all" },
    .{ .name = "flex-direction", .kind = .flex_direction },
    .{ .name = "flex-wrap", .kind = .flex_wrap },
    .{ .name = "flex-flow", .kind = .flex_flow },
    .{ .name = "flex-grow", .kind = .flex_factor },
    .{ .name = "flex-shrink", .kind = .flex_factor },
    .{ .name = "flex-basis", .kind = .flex_basis },
    .{ .name = "flex", .kind = .flex },
    .{ .name = "order", .kind = .integer },
    .{ .name = "z-index", .kind = .integer_auto },
    .{ .name = "display", .kind = .display },
    .{ .name = "-webkit-box-orient", .kind = .keyword, .words = "horizontal vertical inline-axis block-axis" },
    .{ .name = "align-content", .kind = .align_content },
    .{ .name = "justify-content", .kind = .justify_content },
    .{ .name = "align-items", .kind = .align_items },
    .{ .name = "justify-items", .kind = .justify_items },
    .{ .name = "align-self", .kind = .align_self },
    .{ .name = "justify-self", .kind = .justify_self },
    .{ .name = "place-content", .kind = .place_content },
    .{ .name = "place-items", .kind = .place_items },
    .{ .name = "place-self", .kind = .place_self },
    .{ .name = "row-gap", .kind = .gap_side },
    .{ .name = "column-gap", .kind = .gap_side },
    .{ .name = "gap", .kind = .gap },
    .{ .name = "grid-row-gap", .kind = .gap_side },
    .{ .name = "grid-column-gap", .kind = .gap_side },
    .{ .name = "grid-gap", .kind = .gap },
    .{ .name = "top", .kind = .offset },
    .{ .name = "right", .kind = .offset },
    .{ .name = "bottom", .kind = .offset },
    .{ .name = "left", .kind = .offset },
    .{ .name = "inset-block-start", .kind = .offset },
    .{ .name = "inset-inline-end", .kind = .offset },
    .{ .name = "inset-block-end", .kind = .offset },
    .{ .name = "inset-inline-start", .kind = .offset },
    .{ .name = "inset", .kind = .inset },
    .{ .name = "width", .kind = .length_fit },
    .{ .name = "height", .kind = .length_fit },
    .{ .name = "min-width", .kind = .length_fit },
    .{ .name = "min-height", .kind = .length_fit },
    .{ .name = "max-width", .kind = .length_fit },
    .{ .name = "max-height", .kind = .length_fit },
    .{ .name = "inline-size", .kind = .length_fit },
    .{ .name = "block-size", .kind = .length_fit },
    .{ .name = "min-inline-size", .kind = .length_fit },
    .{ .name = "min-block-size", .kind = .length_fit },
    .{ .name = "max-inline-size", .kind = .length_fit },
    .{ .name = "max-block-size", .kind = .length_fit },
    .{ .name = "margin", .kind = .margin },
    .{ .name = "padding", .kind = .padding },
    .{ .name = "margin-top", .kind = .offset },
    .{ .name = "margin-right", .kind = .offset },
    .{ .name = "margin-bottom", .kind = .offset },
    .{ .name = "margin-left", .kind = .offset },
    .{ .name = "padding-top", .kind = .length },
    .{ .name = "padding-right", .kind = .length },
    .{ .name = "padding-bottom", .kind = .length },
    .{ .name = "padding-left", .kind = .length },
    .{ .name = "overflow", .kind = .overflow },
    .{ .name = "overflow-x", .kind = .keyword, .words = "visible hidden clip scroll auto overlay" },
    .{ .name = "overflow-y", .kind = .keyword, .words = "visible hidden clip scroll auto overlay" },
    .{ .name = "overflow-inline", .kind = .keyword, .words = "visible hidden clip scroll auto overlay" },
    .{ .name = "overflow-block", .kind = .keyword, .words = "visible hidden clip scroll auto overlay" },
    .{ .name = "position", .kind = .keyword, .words = "static relative absolute fixed sticky" },
    .{ .name = "visibility", .kind = .keyword, .words = "visible hidden collapse" },
    .{ .name = "box-sizing", .kind = .box, .words = "content-box border-box" },
    .{ .name = "writing-mode", .kind = .keyword, .words = "horizontal-tb vertical-rl vertical-lr sideways-rl sideways-lr" },
    .{ .name = "direction", .kind = .keyword, .words = "ltr rtl" },
    .{ .name = "float", .kind = .keyword, .words = "none left right inline-start inline-end" },
    .{ .name = "clear", .kind = .keyword, .words = "none left right both inline-start inline-end" },
    .{ .name = "text-align", .kind = .keyword, .words = "start end left right center justify match-parent justify-all" },
    .{ .name = "text-align-last", .kind = .keyword, .words = "auto start end left right center justify" },
    .{ .name = "overflow-wrap", .kind = .keyword, .words = "normal break-word anywhere" },
    .{ .name = "word-wrap", .kind = .keyword, .words = "normal break-word anywhere" },
    .{ .name = "word-break", .kind = .keyword, .words = "normal break-all keep-all break-word auto-phrase manual" },
    .{ .name = "white-space-collapse", .kind = .keyword, .words = "collapse discard preserve preserve-breaks preserve-spaces break-spaces" },
    .{ .name = "text-wrap-mode", .kind = .keyword, .words = "wrap nowrap" },
    .{ .name = "text-wrap-style", .kind = .keyword, .words = "auto balance stable pretty avoid-orphans" },
    .{ .name = "text-justify", .kind = .keyword, .words = "auto none inter-word inter-character distribute" },
    .{ .name = "hyphens", .kind = .keyword, .words = "none manual auto" },
    .{ .name = "text-orientation", .kind = .keyword, .words = "mixed upright sideways sideways-right" },
    .{ .name = "forced-color-adjust", .kind = .keyword, .words = "auto none preserve-parent-color" },
    .{ .name = "print-color-adjust", .kind = .keyword, .words = "economy exact" },
    .{ .name = "animation-play-state", .kind = .keyword_list, .words = "running paused" },
    .{ .name = "scroll-behavior", .kind = .keyword, .words = "auto smooth" },
    .{ .name = "resize", .kind = .keyword, .words = "none both horizontal vertical block inline" },
    .{ .name = "user-select", .kind = .keyword, .words = "auto text none contain all" },
    .{ .name = "pointer-events", .kind = .keyword, .words = "auto none visiblePainted visibleFill visibleStroke visible painted fill stroke all bounding-box" },
    .{ .name = "object-fit", .kind = .object_fit },
    .{ .name = "overflow-anchor", .kind = .keyword, .words = "auto none" },
    .{ .name = "scrollbar-width", .kind = .keyword, .words = "auto thin none" },
    .{ .name = "overscroll-behavior", .kind = .overscroll, .words = overscroll_keywords },
    .{ .name = "overscroll-behavior-x", .kind = .keyword, .words = overscroll_keywords },
    .{ .name = "overscroll-behavior-y", .kind = .keyword, .words = overscroll_keywords },
    .{ .name = "overscroll-behavior-inline", .kind = .keyword, .words = overscroll_keywords },
    .{ .name = "overscroll-behavior-block", .kind = .keyword, .words = overscroll_keywords },
    .{ .name = "scrollbar-gutter", .kind = .keyword, .words = "auto stable" },
    .{ .name = "font-kerning", .kind = .keyword, .words = "auto normal none" },
    .{ .name = "font-optical-sizing", .kind = .keyword, .words = "auto none" },
    .{ .name = "font-variant-position", .kind = .keyword, .words = "normal sub super" },
    .{ .name = "font-variant-emoji", .kind = .keyword, .words = "normal text emoji unicode" },
};

fn getProperty(name: []const u8) ?Property {
    for (properties) |p| if (std.ascii.eqlIgnoreCase(p.name, name)) return p;
    if (logicalBorder(name) orelse physicalBorder(name)) |b| return .{ .name = name, .kind = b.kind };
    if (scrollSpacingProperty(name) != null) return .{ .name = name, .kind = .scroll_spacing };
    if (spaced(name) != null) return .{ .name = name, .kind = .logical_spacing };
    return null;
}

fn same(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn word(raw: []const u8, list: []const u8) ?[]const u8 {
    var choices = std.mem.tokenizeScalar(u8, list, ' ');
    while (choices.next()) |piece| if (same(piece, raw)) return piece;
    return null;
}
pub fn one(value: []const u8) Fault!Serial {
    var out: Serial = .{};
    try out.add(value);
    return out;
}
fn sameSerial(a: Serial, b: Serial) bool {
    return std.mem.eql(u8, a.slice(), b.slice());
}

const Unit = enum {
    number,
    percent,
    cap,
    ch,
    cm,
    cqb,
    cqh,
    cqi,
    cqmax,
    cqmin,
    cqw,
    dvb,
    dvh,
    dvi,
    dvmax,
    dvmin,
    dvw,
    em,
    ex,
    ic,
    in,
    lh,
    lvb,
    lvh,
    lvi,
    lvmax,
    lvmin,
    lvw,
    mm,
    pc,
    pt,
    px,
    q,
    rcap,
    rch,
    rem,
    rex,
    ric,
    rlh,
    svb,
    svh,
    svi,
    svmax,
    svmin,
    svw,
    vb,
    vh,
    vi,
    vmax,
    vmin,
    vw,
    s,
    deg,
};
const units = @typeInfo(Unit).@"enum".field_names;
const Width = enum { number, length_percent, time, angle, angle_percent };

const SymbolSource = enum { sign, math_function, sibling_index, sibling_count };
const Symbol = struct {
    source: SymbolSource = .sign,
    coefficient: f64,
    unit: Unit,
    operation_unit: ?Unit = null,
    argument: Serial,
};

const Expr = struct {
    tag: Width,
    coeff: [units.len]f64 = @splat(0),
    nonlinear: bool = false,
    first_unit: Unit,
    had_percent: bool = false,
    used_units: u64 = 0,
    symbols: [4]Symbol = undefined,
    symbol_count: u8 = 0,

    fn scalar(n: f64, unit: Unit) Expr {
        var value: Expr = .{ .tag = switch (unit) {
            .number => .number,
            .s => .time,
            .deg => .angle,
            else => .length_percent,
        }, .first_unit = unit, .had_percent = unit == .percent };
        value.coeff[@backingInt(unit)] = n;
        value.used_units = @as(u64, 1) << @intCast(@backingInt(unit));
        return value;
    }
    fn attach(e: *Expr, part: Symbol) Fault!void {
        if (part.coefficient == 0) return;
        for (e.symbols[0..e.symbol_count]) |*existing| {
            if (existing.source == part.source and existing.unit == part.unit and existing.operation_unit == part.operation_unit and sameSerial(existing.argument, part.argument)) {
                existing.coefficient += part.coefficient;
                if (!std.math.isFinite(existing.coefficient)) return error.Unsupported;
                return;
            }
        }
        if (e.symbol_count == e.symbols.len) return error.Unsupported;
        e.symbols[e.symbol_count] = part;
        e.symbol_count += 1;
    }
    fn add(a: Expr, b: Expr, negative: bool) Fault!Expr {
        if (a.tag != b.tag) return error.Invalid;
        var result = a;
        result.nonlinear = a.nonlinear or b.nonlinear;
        result.had_percent = a.had_percent or b.had_percent;
        result.used_units = a.used_units | b.used_units;
        for (&result.coeff, b.coeff) |*v, n| {
            v.* += if (negative) -n else n;
            if (!std.math.isFinite(v.*) and @popCount(result.used_units) != 1) return error.Unsupported;
        }
        for (b.symbols[0..b.symbol_count]) |part| {
            var copy = part;
            if (negative) copy.coefficient = -copy.coefficient;
            try result.attach(copy);
        }
        return result;
    }
    fn scale(a: Expr, f: f64) Fault!Expr {
        var result = a;
        for (&result.coeff, 0..) |*v, i| {
            if (result.used_units & (@as(u64, 1) << @as(u6, @intCast(i))) == 0) continue;
            v.* *= f;
            if (!std.math.isFinite(v.*) and (@popCount(result.used_units) != 1 or result.symbol_count != 0)) return error.Unsupported;
        }
        for (result.symbols[0..result.symbol_count]) |*part| {
            part.coefficient *= f;
            if (!std.math.isFinite(part.coefficient)) return error.Unsupported;
        }
        return result;
    }
    fn mult(a: Expr, b: Expr, div: bool) Fault!Expr {
        if (div) {
            if (b.tag != .number or b.symbol_count != 0) return error.Unsupported;
            var r = try a.scale(1 / b.coeff[0]);
            r.nonlinear = r.nonlinear or b.nonlinear;
            return r;
        }
        if (a.tag != .number and b.tag != .number) return error.Invalid;
        if (a.tag == .number and a.symbol_count == 0) {
            var r = try b.scale(a.coeff[0]);
            r.nonlinear = r.nonlinear or a.nonlinear;
            return r;
        }
        if (b.tag == .number and b.symbol_count == 0) {
            var r = try a.scale(b.coeff[0]);
            r.nonlinear = r.nonlinear or b.nonlinear;
            return r;
        }
        if (a.symbol_count != 0 and b.symbol_count != 0) return error.Unsupported;
        const symbolic = if (a.symbol_count != 0) a else b;
        const ordinary = if (a.symbol_count != 0) b else a;
        if (symbolic.tag != .number) return error.Unsupported;
        var result = try ordinary.scale(symbolic.coeff[0]);
        if ((symbolic.used_units & 1) == 0) result.used_units = 0;
        for (symbolic.symbols[0..symbolic.symbol_count]) |part| {
            for (ordinary.coeff, 0..) |coef, i| {
                try result.attach(.{ .coefficient = coef * part.coefficient, .unit = @fromBackingInt(@intCast(i)), .source = part.source, .operation_unit = part.operation_unit, .argument = part.argument });
            }
        }
        return result;
    }

    fn count(e: Expr) usize {
        var total: usize = 0;
        total += @popCount(e.used_units);
        for (e.symbols[0..e.symbol_count]) |part| if (part.coefficient != 0) {
            total += 1;
        };
        return total;
    }

    fn emit(e: Expr, out: *Serial, math: bool) Fault!void {
        // A bare tree-counting function is already a math value (specified
        // CSSOM omits an otherwise redundant calc wrapper).
        const standalone_sibling = e.used_units == 0 and e.symbol_count == 1 and
            e.symbols[0].coefficient == 1 and (e.symbols[0].source == .math_function or
            (e.symbols[0].unit == .number and e.symbols[0].source != .sign));
        const enclose = math and !standalone_sibling;
        if (enclose) try out.add("calc(");
        var some = false;
        for (e.coeff, 0..) |value, index| {
            if ((e.used_units & (@as(u64, 1) << @intCast(index))) == 0) continue;
            const unit: Unit = @fromBackingInt(@intCast(index));
            if (some) try out.add(if (value < 0) " - " else " + ");
            const v = if (some) @abs(value) else value;
            if (!std.math.isFinite(v)) {
                try out.add(if (std.math.isNan(v)) "NaN" else if (v < 0) "-infinity" else "infinity");
                if (unit != .number) {
                    try out.add(" * 1");
                    try suffix(out, unit);
                }
            } else {
                if (e.nonlinear) try propertyFloat(out, v) else try out.num(v);
                try suffix(out, unit);
            }
            some = true;
        }
        const mixed = e.count() > 1;
        for (e.symbols[0..e.symbol_count]) |part| {
            if (part.coefficient == 0) continue;
            const value = if (some) @abs(part.coefficient) else part.coefficient;
            if (some) try out.add(if (part.coefficient < 0) " - " else " + ");
            const coefficient_unit: Unit = if (part.operation_unit == part.unit) .number else part.unit;
            const product = coefficient_unit != .number or value != 1;
            if (product and mixed) try out.add("(");
            if (product) {
                try out.num(value);
                try suffix(out, coefficient_unit);
                try out.add(" * ");
            }
            switch (part.source) {
                .sign => {
                    try out.add("sign(");
                    try out.add(part.argument.slice());
                    try out.add(")");
                },
                .math_function => try out.add(part.argument.slice()),
                .sibling_index => try out.add("sibling-index()"),
                .sibling_count => try out.add("sibling-count()"),
            }
            if (product and mixed) try out.add(")");
            some = true;
        }
        if (!some) {
            try out.add("0");
            try suffix(out, e.first_unit);
        }
        if (enclose) try out.add(")");
    }
};

fn suffix(out: *Serial, unit: Unit) Fault!void {
    if (unit != .number) try out.add(if (unit == .percent) "%" else @tagName(unit));
}

fn atom(raw: []const u8) ?Expr {
    if (number(raw)) |v| return .scalar(v, .number);
    if (raw.len > 1 and raw[raw.len - 1] == '%')
        return .scalar(number(raw[0 .. raw.len - 1]) orelse return null, .percent);
    var end = raw.len;
    while (end > 0 and std.ascii.isAlphabetic(raw[end - 1])) end -= 1;
    if (end == raw.len) return null;
    const n = number(raw[0..end]) orelse return null;
    const spelling = raw[end..];
    for (units, 0..) |key, i| {
        if (i > 1 and i != @backingInt(Unit.s) and i != @backingInt(Unit.deg) and same(key, spelling)) return .scalar(n, @fromBackingInt(@intCast(i)));
    }
    return null;
}

const Dimension = enum { ordinary, time, angle, angle_percent, sign_argument, function_argument };
const Calc = struct {
    math_context: ?LengthContext = null,
    math_base: ?f64 = null,
    math_depth: u8 = 0,
    raw: []const u8,
    pos: usize = 0,
    terms: u8 = 0,
    depth: u8 = 0,
    dimensional: Dimension = .ordinary,
    integer_nonfinite: bool = false,

    fn peek(p: *const Calc) u8 {
        return if (p.pos < p.raw.len) p.raw[p.pos] else 0;
    }
    fn white(p: *Calc) Fault!bool {
        const start = p.pos;
        while (p.pos < p.raw.len) {
            if (std.ascii.isWhitespace(p.peek())) p.pos += 1 else if (std.mem.startsWith(u8, p.raw[p.pos..], "/*")) {
                p.pos = (std.mem.indexOfPos(u8, p.raw, p.pos + 2, "*/") orelse return error.Invalid) + 2;
            } else break;
        }
        return p.pos != start;
    }
    fn take(p: *Calc, byte: u8) bool {
        if (p.peek() != byte) return false;
        p.pos += 1;
        return true;
    }
    fn sum(p: *Calc) Fault!Expr {
        var lhs = try p.product();
        while (true) {
            const pre = try p.white();
            const c = p.peek();
            if (c != '+' and c != '-') return lhs;
            if (!pre) return error.Invalid;
            p.pos += 1;
            if (!try p.white()) return error.Invalid;
            lhs = try lhs.add(try p.product(), c == '-');
        }
    }
    fn product(p: *Calc) Fault!Expr {
        var lhs = try p.primary();
        while (true) {
            const prev = p.pos;
            _ = try p.white();
            const c = p.peek();
            if (c != '*' and c != '/') {
                p.pos = prev;
                return lhs;
            }
            p.pos += 1;
            lhs = try lhs.mult(try p.primary(), c == '/');
        }
    }
    fn grouped(p: *Calc) Fault!Expr {
        if (p.depth == 8) return error.Unsupported;
        p.depth += 1;
        defer p.depth -= 1;
        const result = try p.sum();
        _ = try p.white();
        if (!p.take(')')) return error.Invalid;
        return result;
    }
    // Evaluate only finite scalars with identical dimensional units.
    // Relative mixtures that need a basis continue to refuse evaluation.
    fn mathFunction(p: *Calc, name: []const u8) Fault!Expr {
        if (p.depth == 8) return error.Unsupported;
        p.depth += 1;
        defer p.depth -= 1;
        _ = try p.white();
        var strategy: []const u8 = "nearest";
        if (same(name, "round")) {
            const start = p.pos;
            while (std.ascii.isAlphabetic(p.peek()) or p.peek() == '-') p.pos += 1;
            if (word(p.raw[start..p.pos], "nearest up down to-zero")) |s| {
                strategy = s;
                _ = try p.white();
                if (!p.take(',')) return error.Invalid;
            } else p.pos = start;
        }
        const first = try p.sum();
        if (first.symbol_count != 0 or @popCount(first.used_units) != 1) return error.Unsupported;
        var acc = first.coeff[@backingInt(first.first_unit)];
        var optional: f64 = 0;
        var count: usize = 1;
        _ = try p.white();
        while (p.take(',')) {
            if (count == 16) return error.Unsupported;
            const next = try p.sum();
            if (first.tag != next.tag) return error.Invalid;
            if (first.first_unit != next.first_unit or next.symbol_count != 0 or @popCount(next.used_units) != 1) return error.Unsupported;
            const v = next.coeff[@backingInt(next.first_unit)];
            count += 1;
            if (same(name, "min")) {
                acc = @min(acc, v);
            } else if (same(name, "max")) {
                acc = @max(acc, v);
            } else if (same(name, "clamp")) {
                if (count == 2) optional = v else if (count == 3) acc = @max(acc, @min(optional, v)) else return error.Invalid;
            } else if (count == 2) {
                optional = v;
            } else return error.Invalid;
            _ = try p.white();
        }
        if (!p.take(')')) return error.Invalid;
        if (same(name, "clamp") and count != 3) return error.Invalid;
        if (same(name, "round")) {
            if (count == 1) {
                if (first.tag != .number) return error.Invalid;
                optional = 1;
            }
            if (optional <= 0) return error.Unsupported;
            const x = acc / optional;
            const rounded = if (same(strategy, "up")) @ceil(x) else if (same(strategy, "down")) @floor(x) else if (same(strategy, "to-zero")) @trunc(x) else @floor(x + 0.5);
            acc = rounded * optional;
        }
        if (!std.math.isFinite(acc)) return error.Unsupported;
        return Expr.scalar(acc, first.first_unit);
    }
    fn extendedFunction(p: *Calc, op: MathOp) Fault!Expr {
        if (p.depth == 8) return error.Unsupported;
        p.depth += 1;
        defer p.depth -= 1;
        const start_op = p.pos - @tagName(op).len - 1;
        const outer = p.dimensional;
        p.dimensional = .function_argument;
        defer p.dimensional = outer;
        _ = try p.white();
        var strategy: css_math.Strategy = .nearest;
        if (op == .round) {
            const start = p.pos;
            while (std.ascii.isAlphabetic(p.peek()) or p.peek() == '-') p.pos += 1;
            if (css_math.strategy(p.raw[start..p.pos])) |s| {
                strategy = s;
                _ = try p.white();
                if (!p.take(',')) return error.Invalid;
            } else p.pos = start;
        }
        const first = try p.sum();
        const domain: css_math.Domain = switch (first.tag) {
            .number => .number,
            .angle => .angle,
            else => .quantity,
        };
        const output = try op.result(domain);
        var values: [16]Expr = undefined;
        var count: usize = 0;
        var item = first;
        var contextual = false;
        while (true) {
            if (item.tag != first.tag) return error.Invalid;
            if (count == values.len) return error.Unsupported;
            values[count] = item;
            if (item.symbol_count != 0 or @popCount(item.used_units) != 1 or item.first_unit != first.first_unit)
                contextual = true;
            count += 1;
            _ = try p.white();
            if (!p.take(',')) break;
            item = try p.sum();
        }
        if (!p.take(')') or !op.arity(count)) return error.Invalid;
        // atan2() computes a scalar angle, whose two operands cannot have
        // an unresolved or mismatched percentage basis.
        if (op == .atan2 and first.tag == .length_percent) {
            for (values[0..count]) |v| if (v.had_percent != first.had_percent or @popCount(v.used_units & 3) != 0 and @popCount(v.used_units & ~@as(u64, 3)) != 0)
                return error.Invalid;
        }
        if (op == .sign and first.tag == .length_percent and first.had_percent and p.math_base == null) return error.Unsupported;
        if ((op == .sign or op == .atan2) and first.tag == .length_percent and
            first.first_unit != .px and (first.first_unit != .percent or first.had_percent)) contextual = true;
        const result_unit: Unit = switch (output) {
            .number => .number,
            .angle => .deg,
            .quantity => if (contextual and first.tag == .length_percent) .px else first.first_unit,
        };
        if (contextual and p.math_context == null) {
            var result = Expr.scalar(0, result_unit);
            result.used_units = 0;
            result.had_percent = output == .quantity and (for (values[0..count]) |v| {
                if (v.had_percent) break true;
            } else false);
            result.nonlinear = true;
            try result.attach(.{ .source = .math_function, .unit = result_unit, .operation_unit = result_unit, .coefficient = 1, .argument = try one(p.raw[start_op..p.pos]) });
            return result;
        }
        var args: [16]f64 = undefined;
        for (values[0..count], args[0..count]) |v, *dst| {
            if (!contextual) {
                dst.* = v.coeff[@backingInt(v.first_unit)];
            } else {
                const ctx = p.math_context.?;
                const depth = p.math_depth;
                dst.* = switch (v.tag) {
                    .number => try resolveNumber(v, ctx, p.math_base, depth + 1),
                    .angle => try angleQuantityDepth(v, ctx, depth + 1),
                    .time => seconds: {
                        var n = v.coeff[@backingInt(Unit.s)];
                        for (v.symbols[0..v.symbol_count]) |term| {
                            if (term.unit != .s) return error.Invalid;
                            n += term.coefficient * try resolveSymbol(term, ctx, p.math_base, depth + 1);
                        }
                        break :seconds n;
                    },
                    .length_percent => length_px: {
                        const n = try resolveExpr(v, ctx, p.math_base, depth + 1);
                        if (n.percent != null) return error.Unsupported;
                        break :length_px n.px;
                    },
                    .angle_percent => return error.Unsupported,
                };
            }
        }
        const value = try css_math.evaluate(op, domain, args[0..count], strategy);
        var r = Expr.scalar(value, result_unit);
        r.nonlinear = true;
        return r;
    }
    fn signFunction(p: *Calc) Fault!Expr {
        const outer = p.dimensional;
        p.dimensional = .function_argument;
        defer p.dimensional = outer;
        const input = try p.grouped();
        if (input.symbol_count == 0 and @popCount(input.used_units) == 1 and
            (input.first_unit == .number or input.first_unit == .deg or input.first_unit == .px))
        {
            const n = input.coeff[@backingInt(input.first_unit)];
            var r = Expr.scalar(try css_math.evaluate(.sign, .number, &.{n}, .nearest), .number);
            r.nonlinear = true;
            return r;
        }
        var arg: Serial = .{};
        if (input.symbol_count != 0) return error.Unsupported;
        try input.emit(&arg, false);
        var value = Expr.scalar(0, .number);
        value.used_units = 0;
        try value.attach(.{ .unit = .number, .coefficient = 1, .argument = arg });
        return value;
    }

    fn primary(p: *Calc) Fault!Expr {
        _ = try p.white();
        if (p.terms == 64) return error.Unsupported;
        p.terms += 1;
        if (p.take('(')) return p.grouped();
        if (MathOp.starts(p.raw[p.pos..])) |op| {
            p.pos += @tagName(op).len + 1;
            return switch (op) {
                .min, .max, .clamp => p.mathFunction(@tagName(op)),
                .sign => p.signFunction(),
                else => p.extendedFunction(op),
            };
        }
        {
            for ([_]struct { []const u8, f64 }{
                .{ "nan", std.math.nan(f64) }, .{ "infinity", std.math.inf(f64) }, .{ "-infinity", -std.math.inf(f64) },
            }) |entry| {
                if (!std.ascii.startsWithIgnoreCase(p.raw[p.pos..], entry[0])) continue;
                const next = p.pos + entry[0].len;
                if (next < p.raw.len and (std.ascii.isAlphanumeric(p.raw[next]) or p.raw[next] == '_' or p.raw[next] == '-')) continue;
                p.pos = next;
                return Expr.scalar(entry[1], .number);
            }
        }

        for ([_]struct { []const u8, SymbolSource }{
            .{ "sibling-index(", .sibling_index },
            .{ "sibling-count(", .sibling_count },
        }) |entry| {
            if (!std.ascii.startsWithIgnoreCase(p.raw[p.pos..], entry[0])) continue;
            p.pos += entry[0].len;
            _ = try p.white();
            if (!p.take(')')) return error.Invalid;
            var value = Expr.scalar(0, .number);
            value.used_units = 0;
            try value.attach(.{ .unit = .number, .coefficient = 1, .source = entry[1], .argument = .{} });
            return value;
        }
        for ([_]struct { []const u8, f64 }{ .{ "pi", std.math.pi }, .{ "e", std.math.e } }) |entry| {
            if (!std.ascii.startsWithIgnoreCase(p.raw[p.pos..], entry[0])) continue;
            const next = p.pos + entry[0].len;
            if (next < p.raw.len and (std.ascii.isAlphanumeric(p.raw[next]) or p.raw[next] == '_' or p.raw[next] == '-')) continue;
            p.pos = next;
            return Expr.scalar(entry[1], .number);
        }
        if (p.raw.len - p.pos >= 5 and same(p.raw[p.pos..][0..5], "calc(")) {
            p.pos += 5;
            return p.grouped();
        }
        const start = p.pos;
        if (p.peek() == '+' or p.peek() == '-') p.pos += 1;
        while (std.ascii.isDigit(p.peek())) p.pos += 1;
        if (p.take('.')) while (std.ascii.isDigit(p.peek())) {
            p.pos += 1;
        };
        if ((p.peek() == 'e' or p.peek() == 'E') and p.pos + 1 < p.raw.len) {
            const next = p.raw[p.pos + 1];
            if (std.ascii.isDigit(next) or next == '+' or next == '-') {
                p.pos += 1;
                if (p.peek() == '+' or p.peek() == '-') p.pos += 1;
                while (std.ascii.isDigit(p.peek())) p.pos += 1;
            }
        }
        const unit_start = p.pos;
        while (std.ascii.isAlphabetic(p.peek())) p.pos += 1;
        if (p.dimensional == .time and p.pos != unit_start) {
            const u = word(p.raw[unit_start..p.pos], "s ms") orelse return error.Invalid;
            const n = number(p.raw[start..unit_start]) orelse return error.Invalid;
            return Expr.scalar(if (same(u, "ms")) n / 1000 else n, .s);
        }
        if ((p.dimensional == .angle or p.dimensional == .angle_percent) and p.pos != unit_start) {
            const a = cssAngle(p.raw[start..p.pos]) orelse return error.Invalid;
            var n = Expr.scalar(angleDegrees(a), .deg);
            if (p.dimensional == .angle_percent) n.tag = .angle_percent;
            return n;
        }
        if (p.dimensional == .function_argument and p.pos != unit_start) {
            if (word(p.raw[unit_start..p.pos], "s ms")) |u| {
                const n = number(p.raw[start..unit_start]) orelse return error.Invalid;
                return Expr.scalar(if (same(u, "ms")) n / 1000 else n, .s);
            }
        }
        if ((p.dimensional == .sign_argument or p.dimensional == .function_argument) and p.pos != unit_start) {
            if (cssAngle(p.raw[start..p.pos])) |angle| return Expr.scalar(angleDegrees(angle), .deg);
        }
        if (p.peek() == '(') return error.Unsupported;
        _ = p.take('%');
        const numerical = atom(p.raw[start..p.pos]) orelse return error.Invalid;
        if (p.dimensional == .angle_percent and numerical.first_unit == .percent) {
            var n = numerical;
            n.tag = .angle_percent;
            return n;
        }
        if (p.dimensional != .ordinary and p.dimensional != .sign_argument and p.dimensional != .function_argument and numerical.tag != .number) return error.Invalid;
        const ratio: f64 = switch (numerical.first_unit) {
            .in => 96,
            .cm => 96.0 / 2.54,
            .mm => 96.0 / 25.4,
            .q => 96.0 / 101.6,
            .pc => 16,
            .pt => 4.0 / 3.0,
            else => return numerical,
        };
        return Expr.scalar(numerical.coeff[@backingInt(numerical.first_unit)] * ratio, .px);
    }
};

fn calc(raw: []const u8) Fault!?Expr {
    return calcWithUnits(raw, .ordinary);
}
fn calcWithUnits(raw: []const u8, dimensional: Dimension) Fault!?Expr {
    const wrapped = raw.len >= 5 and same(raw[0..5], "calc(");
    const new_root = if (MathOp.starts(raw)) |op|
        switch (op) {
            .min, .max, .clamp => false,
            else => true,
        }
    else
        false;
    if (!wrapped and !new_root and !std.ascii.startsWithIgnoreCase(raw, "sibling-index(") and !std.ascii.startsWithIgnoreCase(raw, "sibling-count(")) return null;
    var p: Calc = .{ .raw = raw, .pos = if (wrapped) 5 else 0, .dimensional = dimensional };
    const parsed = if (wrapped) try p.grouped() else try p.primary();
    _ = try p.white();
    if (p.pos != p.raw.len) return error.Invalid;
    return parsed;
}

fn deferred(raw: []const u8) bool {
    return std.mem.indexOfScalar(u8, raw, '(') != null or std.mem.indexOfScalar(u8, raw, '\\') != null;
}

// A type-only proof may reject a fully parsed incompatible expression.
// It never promotes a type-compatible value that the evaluator refused.
const MathType = [6]i8; // length, angle, time, frequency, resolution, flex
const numeric_type: MathType = @splat(0);
const length_type: MathType = .{ 1, 0, 0, 0, 0, 0 };
fn dimensionsEqual(a: MathType, b: MathType) bool {
    return std.mem.eql(i8, &a, &b);
}
const LengthTypeCheck = struct {
    p: Calc,
    fn primary(self: *LengthTypeCheck) Fault!MathType {
        const p = &self.p;
        _ = try p.white();
        if (p.terms == 64 or p.depth == 8) return error.Unsupported;
        p.terms += 1;
        if (p.take('(')) return self.group("calc");
        const start = p.pos;
        while (std.ascii.isAlphabetic(p.peek()) or p.peek() == '-') p.pos += 1;
        if (p.pos != start and p.take('(')) {
            const name = p.raw[start .. p.pos - 1];
            if (word(name, "calc min max clamp sign sibling-index sibling-count") == null) return error.Unsupported;
            if (word(name, "sibling-index sibling-count") != null) {
                _ = try p.white();
                if (!p.take(')')) return error.Invalid;
                return numeric_type;
            }
            return self.group(name);
        }
        p.pos = start;
        while (p.pos < p.raw.len and (std.ascii.isAlphanumeric(p.peek()) or p.peek() == '+' or p.peek() == '-' or p.peek() == '.' or p.peek() == '%')) p.pos += 1;
        const t = p.raw[start..p.pos];
        if (word(t, "pi e nan infinity -infinity") != null) return numeric_type;
        if (atom(t)) |v| return if (v.tag == .number) numeric_type else length_type;
        if (cssAngle(t) != null) return .{ 0, 1, 0, 0, 0, 0 };
        var end = t.len;
        while (end != 0 and std.ascii.isAlphabetic(t[end - 1])) end -= 1;
        if (end == t.len or number(t[0..end]) == null) return error.Unsupported;
        if (word(t[end..], "s ms") != null) return .{ 0, 0, 1, 0, 0, 0 };
        if (word(t[end..], "hz khz") != null) return .{ 0, 0, 0, 1, 0, 0 };
        if (word(t[end..], "dpi dpcm dppx x") != null) return .{ 0, 0, 0, 0, 1, 0 };
        if (same(t[end..], "fr")) return .{ 0, 0, 0, 0, 0, 1 };
        return error.Unsupported;
    }
    fn group(self: *LengthTypeCheck, name: []const u8) Fault!MathType {
        const p = &self.p;
        p.depth += 1;
        defer p.depth -= 1;
        const first = try self.sum();
        var count: usize = 1;
        _ = try p.white();
        while (p.take(',')) {
            if (count == 16) return error.Unsupported;
            if (!dimensionsEqual(first, try self.sum())) return error.Invalid;
            count += 1;
            _ = try p.white();
        }
        if (!p.take(')')) return error.Invalid;
        if (word(name, "calc sign") != null and count != 1 or same(name, "clamp") and count != 3) return error.Invalid;
        return if (same(name, "sign")) numeric_type else first;
    }
    fn product(self: *LengthTypeCheck) Fault!MathType {
        const p = &self.p;
        var lhs = try self.primary();
        while (true) {
            const prev = p.pos;
            _ = try p.white();
            const ch = p.peek();
            if (ch != '*' and ch != '/') {
                p.pos = prev;
                return lhs;
            }
            p.pos += 1;
            const rhs = try self.primary();
            for (0..lhs.len) |i| {
                const e: i16 = @as(i16, lhs[i]) + if (ch == '*') @as(i16, rhs[i]) else -@as(i16, rhs[i]);
                if (e < -16 or e > 16) return error.Unsupported;
                lhs[i] = @intCast(e);
            }
        }
    }
    fn sum(self: *LengthTypeCheck) Fault!MathType {
        const p = &self.p;
        const lhs = try self.product();
        while (true) {
            const pre = try p.white();
            const ch = p.peek();
            if (ch != '+' and ch != '-') return lhs;
            if (!pre) return error.Invalid;
            p.pos += 1;
            if (!try p.white()) return error.Invalid;
            if (!dimensionsEqual(lhs, try self.product())) return error.Invalid;
        }
    }
    fn check(raw: []const u8) Fault!MathType {
        var self: LengthTypeCheck = .{ .p = .{ .raw = raw } };
        const result = try self.primary();
        _ = try self.p.white();
        if (self.p.pos != raw.len) return error.Invalid;
        return result;
    }
};

fn length(raw: []const u8, negative: bool, keywords: []const u8) Fault!Serial {
    if (word(raw, keywords)) |token| return one(token);
    var output: Serial = .{};
    if (calc(raw) catch |err| fail: {
        if (err != error.Unsupported or trackFunction(raw, "calc") == null) return err;
        const typ = try LengthTypeCheck.check(raw);
        if (!dimensionsEqual(typ, length_type)) return error.Invalid;
        break :fail null;
    }) |e| {
        if (e.tag != .length_percent) return error.Invalid;
        try e.emit(&output, true);
        return output;
    }
    if (atom(raw)) |value| {
        var e = value;
        const n = e.coeff[@backingInt(e.first_unit)];
        if (!negative and n < 0) return error.Invalid;
        if (e.tag == .number) {
            if (n != 0) return error.Invalid;
            e = .scalar(0, .px);
        }
        try e.emit(&output, false);
        return output;
    }
    return if (deferred(raw)) error.Unsupported else error.Invalid;
}

fn integer(raw: []const u8, auto: bool) Fault!Serial {
    if (auto and same(raw, "auto")) return one("auto");
    if (try calc(raw)) |e| {
        if (e.tag != .number) return error.Invalid;
        var out: Serial = .{};
        try e.emit(&out, true);
        return out;
    }
    if (deferred(raw)) return error.Unsupported;
    const at: usize = if (raw.len > 0 and (raw[0] == '+' or raw[0] == '-')) 1 else 0;
    if (at == raw.len) return error.Invalid;
    for (raw[at..]) |c| if (!std.ascii.isDigit(c)) return error.Invalid;
    const value = std.fmt.parseInt(i64, raw, 10) catch return error.Unsupported;
    var out: Serial = .{};
    try out.num(@floatFromInt(std.math.clamp(value, std.math.minInt(i32), std.math.maxInt(i32))));
    return out;
}

fn factor(raw: []const u8) Fault!Serial {
    var out: Serial = .{};
    if (try calc(raw)) |e| {
        if (e.tag != .number) return error.Invalid;
        try e.emit(&out, true);
        return out;
    }
    const n = number(raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    if (n < 0) return error.Invalid;
    try out.num(n);
    return out;
}

fn cssTag(out: *Serial, name: []const u8) Fault!void {
    for (name) |c| try out.add(&.{if (c == '_') @as(u8, '-') else c});
}

fn basis(raw: []const u8) Fault!Serial {
    if (raw.len >= 12 and same(raw[0..12], "anchor-size(")) return error.Invalid;
    return length(raw, false, "auto content min-content max-content fit-content stretch stretch-fit contain");
}

fn flex(raw: []const []const u8) Fault!Serial {
    if (raw.len == 1 and same(raw[0], "none")) return one("0 0 auto");
    var factors: [2]Serial = undefined;
    var count: usize = 0;
    var base: ?Serial = null;
    var closed = false;
    for (raw) |token| {
        if (count < 2 and !closed) {
            if (factor(token)) |f| {
                factors[count] = f;
                count += 1;
                continue;
            } else |err| if (err == error.Unsupported) return err;
        }
        if (base != null) return error.Invalid;
        base = try basis(token);
        if (count != 0) closed = true;
    }
    var out: Serial = .{};
    try out.add(if (count > 0) factors[0].slice() else "1");
    try out.add(" ");
    try out.add(if (count > 1) factors[1].slice() else "1");
    try out.add(" ");
    try out.add(if (base) |*b| b.slice() else "0%");
    return out;
}

fn display(raw: []const []const u8) Fault!Serial {
    if (raw.len == 1) {
        const single = word(raw[0], "none contents table-row-group table-header-group table-footer-group table-row table-column-group table-column table-cell table-caption ruby-base ruby-text ruby-base-container ruby-text-container inline-block inline-table inline-flex inline-grid -webkit-box -webkit-inline-box") orelse "";
        if (single.len > 0) return one(single);
        if (word(raw[0], "-webkit-flex -webkit-inline-flex")) |alias| return one(alias[8..]);
    }
    var outer: ?[]const u8 = null;
    var inner: ?[]const u8 = null;
    var list = false;
    for (raw) |s| {
        if (word(s, "block inline run-in")) |o| {
            if (outer != null) return error.Invalid;
            outer = o;
        } else if (word(s, "flow flow-root table flex grid ruby math")) |i| {
            if (inner != null) return error.Invalid;
            inner = i;
        } else if (same(s, "list-item")) {
            if (list) return error.Invalid;
            list = true;
        } else return error.Invalid;
    }
    const i = inner orelse "flow";
    const o = outer orelse if (same(i, "ruby") or same(i, "math")) "inline" else "block";
    if (list and !(same(i, "flow") or same(i, "flow-root"))) return error.Invalid;
    var out: Serial = .{};
    if (list) {
        if (!same(o, "block")) {
            try out.add(o);
            try out.add(" ");
        }
        if (!same(i, "flow")) {
            try out.add(i);
            try out.add(" ");
        }
        try out.add("list-item");
        return out;
    }
    if (same(i, "flow")) return one(o);
    if (same(o, "inline") and same(i, "flow-root")) return one("inline-block");
    if (same(o, "inline") and word(i, "flex grid table") != null) {
        try out.add("inline-");
        try out.add(i);
        return out;
    }
    if ((same(o, "block") and !same(i, "ruby") and !same(i, "math")) or (same(o, "inline") and word(i, "ruby math") != null)) return one(i);
    try out.add(o);
    try out.add(" ");
    try out.add(i);
    return out;
}

fn alignParts(kind: Kind, raw: []const []const u8) Fault!Serial {
    const content = kind == .align_content or kind == .justify_content;
    const justify = kind == .justify_content or kind == .justify_items or kind == .justify_self;
    const self = kind == .align_self or kind == .justify_self;
    const legacy = kind == .justify_items;
    if (raw.len == 0 or raw.len > 2) return error.Invalid;
    const name = raw[raw.len - 1];
    if (raw.len == 1) {
        if (word(name, "normal stretch") != null) return one(word(name, "normal stretch").?);
        if (self and same(name, "auto")) return one("auto");
        if (legacy and same(name, "legacy")) return one("legacy");
        if (kind != .justify_content and same(name, "baseline")) return one("baseline");
        if (content and word(name, "space-between space-around space-evenly") != null) return one(word(name, "space-between space-around space-evenly").?);
    } else {
        if (kind != .justify_content and same(name, "baseline")) {
            if (same(raw[0], "first")) return one("baseline");
            if (same(raw[0], "last")) return one("last baseline");
            return error.Invalid;
        }
        if (legacy and (same(raw[0], "legacy") or same(name, "legacy"))) {
            const direction = word(if (same(raw[0], "legacy")) name else raw[0], "left right center") orelse return error.Invalid;
            var out = try one("legacy ");
            try out.add(direction);
            return out;
        }
    }
    const pos = word(name, "center start end flex-start flex-end flow-start flow-end") orelse
        (if (!content) word(name, "self-start self-end") else null) orelse
        (if (justify) word(name, "left right") else null) orelse
        (if (raw.len == 2 and !content and same(name, "normal")) @as(?[]const u8, "normal") else null) orelse return error.Invalid;
    if (raw.len == 1) return one(pos);
    const overflow = word(raw[0], "safe unsafe") orelse return error.Invalid;
    var out = try one(overflow);
    try out.add(" ");
    try out.add(pos);
    return out;
}
fn alignmentParts(kind: Kind, raw: []const []const u8) Fault![2]Serial {
    const left: Kind = switch (kind) {
        .place_content => .align_content,
        .place_items => .align_items,
        .place_self => .align_self,
        else => unreachable,
    };
    const right: Kind = switch (kind) {
        .place_content => .justify_content,
        .place_items => .justify_items,
        .place_self => .justify_self,
        else => unreachable,
    };
    if (alignParts(left, raw)) |single| {
        if (alignParts(right, raw)) |other| return .{ single, other } else |_| {}
        if (left == .align_content and (same(single.slice(), "baseline") or same(single.slice(), "last baseline"))) {
            return .{ single, try one("start") };
        }
    } else |_| {}
    for (1..raw.len) |at| {
        const a = alignParts(left, raw[0..at]) catch continue;
        const b = alignParts(right, raw[at..]) catch continue;
        return .{ a, b };
    }
    return error.Invalid;
}

fn shorthandAlign(kind: Kind, raw: []const []const u8) Fault!Serial {
    const parts = try alignmentParts(kind, raw);
    if (sameSerial(parts[0], parts[1])) return parts[0];
    var out = parts[0];
    try out.add(" ");
    try out.add(parts[1].slice());
    return out;
}

/// Declarations and standalone value checks share the same axis expansion,
/// including the distinct default for the content baseline pair.
pub fn alignmentShorthandComponents(name: []const u8, raw: []const u8) Fault![2]Serial {
    const kind: Kind = if (same(name, "place-content")) .place_content else if (same(name, "place-items")) .place_items else if (same(name, "place-self")) .place_self else return error.Invalid;
    var parts: [8][]const u8 = undefined;
    return alignmentParts(kind, try valueTokens(raw, &parts));
}

fn quad(values: []const []const u8, kind: Kind) Fault!Serial {
    if (values.len == 0 or values.len > 4) return error.Invalid;
    var v: [4]Serial = undefined;
    for (values, 0..) |value, i| v[i] = try length(value, kind != .padding, if (kind != .padding) "auto" else "");
    if (values.len == 1) return v[0];
    if (values.len == 2) {
        v[2] = v[0];
        v[3] = v[1];
    }
    if (values.len == 3) v[3] = v[1];
    var n: usize = 4;
    if (sameSerial(v[1], v[3])) {
        n = 3;
        if (sameSerial(v[0], v[2])) {
            n = 2;
            if (sameSerial(v[0], v[1])) n = 1;
        }
    }
    var out = v[0];
    for (v[1..n]) |piece| {
        try out.add(" ");
        try out.add(piece.slice());
    }
    return out;
}

const Groups = struct { exclusive: []const u8, alternatives: []const []const u8, required_any: u8 = 0 };
fn groupsProperty(name: []const u8) ?Groups {
    if (same(name, "font-variant-numeric")) return .{ .exclusive = "normal", .alternatives = &.{ "lining-nums oldstyle-nums", "proportional-nums tabular-nums", "diagonal-fractions stacked-fractions", "ordinal", "slashed-zero" } };
    if (same(name, "font-variant-east-asian")) return .{ .exclusive = "normal", .alternatives = &.{ "jis78 jis83 jis90 jis04 simplified traditional", "full-width proportional-width", "ruby" } };
    if (same(name, "font-variant-ligatures")) return .{ .exclusive = "normal none", .alternatives = &.{ "common-ligatures no-common-ligatures", "discretionary-ligatures no-discretionary-ligatures", "historical-ligatures no-historical-ligatures", "contextual no-contextual" } };
    if (same(name, "font-synthesis")) return .{ .exclusive = "none", .alternatives = &.{ "weight", "style oblique-only", "small-caps", "position" } };
    if (same(name, "text-transform")) return .{ .exclusive = "none math-auto", .alternatives = &.{ "capitalize uppercase lowercase", "full-width", "full-size-kana" } };
    if (same(name, "text-autospace")) return .{ .exclusive = "normal auto no-autospace", .alternatives = &.{ "ideograph-alpha", "ideograph-numeric", "punctuation", "insert replace" }, .required_any = 0b0111 };
    if (same(name, "hanging-punctuation")) return .{ .exclusive = "none", .alternatives = &.{ "first", "force-end allow-end", "last" } };
    if (same(name, "text-decoration-line")) return .{ .exclusive = "none spelling-error grammar-error", .alternatives = &.{ "underline", "overline", "line-through", "blink" } };
    if (same(name, "text-decoration-skip-spaces")) return .{ .exclusive = "none all", .alternatives = &.{ "start", "end" } };
    if (same(name, "text-underline-position")) return .{ .exclusive = "auto", .alternatives = &.{ "under from-font", "left right" } };
    if (same(name, "text-emphasis-position")) return .{ .exclusive = "auto", .alternatives = &.{ "over under", "left right" }, .required_any = 1 };
    return null;
}
fn groupedWords(name: []const u8, tokens: []const []const u8) Fault!Serial {
    const group = groupsProperty(name) orelse return error.Unsupported;
    if (tokens.len == 1) if (word(tokens[0], group.exclusive)) |selected| return one(selected);
    var contents: [8]?[]const u8 = @splat(null);
    var set: u8 = 0;
    for (tokens) |token| {
        var chosen = false;
        for (group.alternatives, 0..) |names, index| {
            if (word(token, names)) |canonical| {
                if (contents[index] != null) return error.Invalid;
                contents[index] = canonical;
                set |= @as(u8, 1) << @intCast(index);
                chosen = true;
                break;
            }
        }
        if (!chosen) return error.Invalid;
    }
    if (group.required_any != 0 and (set & group.required_any) == 0) return error.Invalid;
    if (same(name, "text-emphasis-position") and contents[1] != null and same(contents[1].?, "right")) contents[1] = null;
    var out: Serial = .{};
    for (contents[0..group.alternatives.len]) |maybe| if (maybe) |token| {
        if (out.len > 0) try out.add(" ");
        try out.add(token);
    };
    return out;
}
fn textIndent(tokens: []const []const u8) Fault!Serial {
    var indent: ?Serial = null;
    var hanging = false;
    var line = false;
    for (tokens) |token| {
        if (same(token, "hanging")) {
            if (hanging) return error.Invalid;
            hanging = true;
        } else if (same(token, "each-line")) {
            if (line) return error.Invalid;
            line = true;
        } else {
            if (indent != null) return error.Invalid;
            indent = try length(token, true, "");
        }
    }
    var out = indent orelse return error.Invalid;
    if (hanging) try out.add(" hanging");
    if (line) try out.add(" each-line");
    return out;
}
fn textWrap(tokens: []const []const u8) Fault!Serial {
    var mode: ?[]const u8 = null;
    var wrapping: ?[]const u8 = null;
    for (tokens) |token| {
        if (word(token, "wrap nowrap")) |valid| {
            if (wrapping != null) return error.Invalid;
            wrapping = valid;
        } else if (word(token, "auto balance stable pretty")) |valid| {
            if (mode != null) return error.Invalid;
            mode = valid;
        } else return error.Invalid;
    }
    if (same(mode orelse "auto", "auto")) return one(wrapping orelse "wrap");
    if (same(wrapping orelse "wrap", "wrap")) return one(mode.?);
    var out = try one("nowrap ");
    try out.add(mode.?);
    return out;
}
fn numberOrLength(raw: []const u8, name: []const u8) Fault!Serial {
    if (same(raw, "normal") and same(name, "line-height")) return one("normal");
    if (try calc(raw)) |e| {
        if (same(name, "tab-size") and e.had_percent) return error.Invalid;
        var out: Serial = .{};
        try e.emit(&out, true);
        return out;
    }
    if (number(raw)) |v| {
        if (v < 0) return error.Invalid;
        var out: Serial = .{};
        try out.num(v);
        return out;
    }
    if (same(name, "tab-size") and std.mem.endsWith(u8, raw, "%")) return error.Invalid;
    return length(raw, false, "");
}
fn lengthFit(prop: Property, raw: []const u8) Fault!Serial {
    const is_max = std.ascii.startsWithIgnoreCase(prop.name, "max-");
    const keywords = if (is_max) "none min-content max-content fit-content stretch -webkit-fill-available -moz-available" else "auto min-content max-content fit-content stretch -webkit-fill-available -moz-available";
    if (raw.len > 13 and same(raw[0..12], "fit-content(") and raw[raw.len - 1] == ')') {
        const inside = std.mem.trim(u8, raw[12 .. raw.len - 1], " \t\r\n");
        const basis_value = try length(inside, false, "");
        var out = try one("fit-content(");
        try out.add(basis_value.slice());
        try out.add(")");
        return out;
    }
    return length(raw, false, keywords);
}
fn offsetWords(prop: Property) []const u8 {
    if (same(prop.name, "outline-offset")) return "";
    if (same(prop.name, "text-decoration-thickness")) return "auto from-font";
    if (same(prop.name, "baseline-shift")) return "sub super top center bottom";
    if (same(prop.name, "letter-spacing") or same(prop.name, "word-spacing")) return "normal";
    if (same(prop.name, "vertical-align")) return "baseline sub super text-top text-bottom middle top bottom";
    return "auto";
}
fn noPercent(raw: []const u8) Fault!void {
    if (try calc(raw)) |e| {
        if (e.had_percent) return error.Invalid;
    } else if (atom(raw)) |value| {
        if (value.had_percent) return error.Invalid;
    }
}
fn withOffset(prop: Property, raw: []const u8) Fault!Serial {
    if (same(prop.name, "outline-offset")) try noPercent(raw);
    return length(raw, true, offsetWords(prop));
}
fn commaList(input: []const u8, words: []const u8) Fault!Serial {
    var list = std.mem.splitScalar(u8, input, ',');
    var output: Serial = .{};
    var count: usize = 0;
    while (list.next()) |part| {
        var tokens: Tokens = .{ .raw = part };
        const token = (tokens.next() catch return error.Unsupported) orelse return error.Invalid;
        if ((tokens.next() catch return error.Unsupported) != null) return error.Invalid;
        if (deferred(token)) return error.Unsupported;
        const choice = word(token, words) orelse return error.Invalid;
        if (count == 16) return error.Unsupported;
        if (count > 0) try output.add(", ");
        try output.add(choice);
        count += 1;
    }
    return output;
}
fn prefixedLength(prop: Property, raw: []const u8) Fault!Serial {
    if (same(prop.name, "outline-width")) {
        try noPercent(raw);
        return length(raw, false, "thin medium thick");
    }
    return length(raw, false, "");
}
fn fontWeight(raw: []const u8) Fault!Serial {
    if (word(raw, "normal bold bolder lighter")) |n| return one(n);
    if (try calc(raw)) |e| {
        if (e.tag != .number) return error.Invalid;
        var out: Serial = .{};
        try e.emit(&out, true);
        return out;
    }
    const n = number(raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    if (n < 1 or n > 1000) return error.Invalid;
    var out: Serial = .{};
    try out.num(n);
    return out;
}

fn singleScalar(raw: []const u8, prop: Property) Fault!Serial {
    if (word(raw, prop.words)) |key| return one(key);
    if (deferred(raw)) return error.Unsupported;
    const nonnegative = std.mem.endsWith(u8, prop.name, "duration") or prop.kind == .scalar_list;
    var value = raw;
    var unit: []const u8 = "";
    if (prop.kind == .time_list) {
        var end = raw.len;
        while (end > 0 and std.ascii.isAlphabetic(raw[end - 1])) end -= 1;
        unit = word(raw[end..], "s ms") orelse return error.Invalid;
        value = raw[0..end];
    }
    const n = number(value) orelse return error.Invalid;
    if (nonnegative and n < 0) return error.Invalid;
    var out: Serial = .{};
    try out.num(n);
    try out.add(unit);
    return out;
}

/// Computed time lists convert all terms to seconds before serialization.
/// Negative math in a duration is clamped at computed-value time only.
pub fn timeValue(input: []const u8, name: []const u8, computed: bool) Fault!Serial {
    return timeValueWithContext(input, name, if (computed) .{} else null);
}

pub fn timeValueWithContext(input: []const u8, name: []const u8, ctx: ?LengthContext) Fault!Serial {
    const computed = ctx != null;
    if (word(std.mem.trim(u8, input, css_space), common_keywords)) |wide| return one(wide);
    const duration = std.mem.endsWith(u8, name, "duration");
    var list: CssList = .{ .rest = input };
    var out: Serial = .{};
    for (0..16) |i| {
        const t = (try list.next()) orelse return out;
        if (i != 0) try out.add(", ");
        if (same(t, "auto") and same(name, "animation-duration")) {
            try out.add("auto");
        } else if (try calcWithUnits(t, .time)) |e| {
            if (e.tag != .time) return error.Invalid;
            if (computed) {
                var secs = e.coeff[@backingInt(Unit.s)];
                for (e.symbols[0..e.symbol_count]) |part| {
                    if (part.unit != .s) return error.Invalid;
                    if (part.coefficient != 0) secs += part.coefficient * try resolveSymbol(part, ctx.?, null, 0);
                }
                if (!std.math.isFinite(secs)) return error.Unsupported;
                secs = if (secs == 0) 0 else secs;
                try out.num(if (duration) @max(0, secs) else secs);
                try out.add("s");
            } else try e.emit(&out, true);
        } else {
            const token = try singleScalar(t, .{ .name = name, .kind = .time_list });
            if (!computed) {
                try out.add(token.slice());
            } else {
                const v = token.slice();
                const ms = std.mem.endsWith(u8, v, "ms");
                const n = number(v[0 .. v.len - @as(usize, if (ms) 2 else 1)]) orelse return error.Invalid;
                try out.num(if (ms) n / 1000 else n);
                try out.add("s");
            }
        }
    }
    return if (list.exhausted) out else error.Unsupported;
}

/// Animation counts are a comma-separated list of nonnegative numbers or
/// infinite; unlike integer-valued CSS properties, fractions are retained.
pub fn animationIterationCount(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords)) |wide| return one(wide);
    var list: CssList = .{ .rest = raw };
    var out: Serial = .{};
    for (0..16) |i| {
        const term = (try list.next()) orelse return out;
        if (i != 0) try out.add(", ");
        if (same(term, "infinite")) {
            try out.add("infinite");
        } else if (try calc(term)) |e| {
            if (e.tag != .number) return error.Invalid;
            if (ctx) |context| {
                const value = try resolveNumber(e, context, null, 0);
                if (!std.math.isFinite(value)) return error.Unsupported;
                try out.num(@max(0, value));
            } else try e.emit(&out, true);
        } else {
            if (deferred(term)) return error.Unsupported;
            const value = number(term) orelse return error.Invalid;
            if (value < 0) return error.Invalid;
            try out.num(value);
        }
    }
    return if (list.exhausted) out else error.Unsupported;
}

fn textOverflow(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 0 or tokens.len > 2) return error.Invalid;
    for (tokens) |token| {
        if (word(token, "clip ellipsis") != null) continue;
        if (token.len >= 2 and (token[0] == '"' or token[0] == '\'') and token[token.len - 1] == token[0])
            continue;
        if (deferred(token) or same(token, "fade") or trackFunction(token, "fade") != null) return error.Unsupported;
        return error.Invalid;
    }
    if (tokens.len != 1) return error.Unsupported;
    return one(word(tokens[0], "clip ellipsis") orelse return error.Unsupported);
}

fn scalarList(input: []const u8, prop: Property) Fault!Serial {
    // Nested math/variables are a separate typed grammar, not invalid lists.
    if (std.mem.indexOfScalar(u8, input, '(') != null or std.mem.indexOfScalar(u8, input, '\\') != null or std.mem.indexOf(u8, input, "/*") != null)
        return error.Unsupported;
    var values = std.mem.splitScalar(u8, input, ',');
    var out: Serial = .{};
    var count: usize = 0;
    while (values.next()) |value| {
        var parts: Tokens = .{ .raw = value };
        const raw = (parts.next() catch return error.Unsupported) orelse return error.Invalid;
        if ((parts.next() catch return error.Unsupported) != null) return error.Invalid;
        if (count == 0 and values.index == null) if (word(raw, "inherit initial unset revert revert-layer")) |key| return one(key);
        if (count == 16) return error.Unsupported;
        if (count != 0) try out.add(", ");
        const serial = try singleScalar(raw, prop);
        try out.add(serial.slice());
        count += 1;
    }
    return out;
}

fn hasLengthUnit(e: Expr) bool {
    if (e.used_units & ~@as(u64, 3) != 0) return true;
    for (e.symbols[0..e.symbol_count]) |term| if (term.unit != .number and term.unit != .percent) return true;
    return false;
}
fn opacity(raw: []const u8) Fault!Serial {
    if (try calc(raw)) |e| {
        if (e.tag != .number and !(e.tag == .length_percent and e.had_percent and !hasLengthUnit(e))) return error.Invalid;
        var out: Serial = .{};
        try e.emit(&out, true);
        return out;
    }
    const percent = std.mem.endsWith(u8, raw, "%");
    const n = number(if (percent) raw[0 .. raw.len - 1] else raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    var out: Serial = .{};
    try out.num(if (percent) n / 100 else n);
    return out;
}

fn snapPair(kind: Kind, parts: []const []const u8) Fault!Serial {
    if (parts.len > 2) return error.Invalid;
    if (kind == .snap_type) {
        if (same(parts[0], "none")) return if (parts.len == 1) one("none") else error.Invalid;
        const axis = word(parts[0], "x y block inline both pair") orelse return error.Invalid;
        var out = try one(axis);
        if (parts.len == 2) {
            const strictness = word(parts[1], "mandatory proximity") orelse return error.Invalid;
            if (same(strictness, "mandatory")) try out.add(" mandatory");
        }
        return out;
    }
    if (kind == .object_fit) {
        const a = word(parts[0], "fill contain cover none scale-down") orelse return error.Invalid;
        if (parts.len == 1) return one(a);
        const other = if (same(a, "scale-down")) parts[1] else if (same(parts[1], "scale-down")) a else return error.Invalid;
        if (same(other, "contain")) return one("scale-down");
        if (same(other, "cover")) return one("cover scale-down");
        return error.Invalid;
    }
    const accepted = "none start end center";
    const a = word(parts[0], accepted) orelse return error.Invalid;
    var out = try one(a);
    if (parts.len == 2) {
        const b = word(parts[1], accepted) orelse return error.Invalid;
        if (!same(a, b)) {
            try out.add(" ");
            try out.add(b);
        }
    }
    return out;
}

const ShapeParts = struct {
    items: [24][]const u8 = undefined,
    len: usize = 0,
    fn read(raw: []const u8) Fault!ShapeParts {
        var it: Tokens = .{ .raw = raw };
        var self: ShapeParts = .{};
        while (it.next() catch return error.Unsupported) |item| {
            if (self.len == self.items.len) return error.Unsupported;
            self.items[self.len] = item;
            self.len += 1;
        }
        return self;
    }
    fn slice(self: *const ShapeParts) []const []const u8 {
        return self.items[0..self.len];
    }
};

fn shapePosition(out: *Serial, raw: []const []const u8) Fault!void {
    const x = "left right center";
    const y = "top bottom center";
    if (raw.len == 4) {
        const a = raw[0];
        const b = raw[2];
        const flip = word(a, "top bottom") != null and word(b, "left right") != null;
        if (!flip and !(word(a, "left right") != null and word(b, "top bottom") != null)) return error.Invalid;
        const horizontal: usize = if (flip) 2 else 0;
        const vertical: usize = if (flip) 0 else 2;
        try out.add(word(raw[horizontal], x).?);
        try out.add(" ");
        try out.add((try length(raw[horizontal + 1], true, "")).slice());
        try out.add(" ");
        try out.add(word(raw[vertical], y).?);
        try out.add(" ");
        try out.add((try length(raw[vertical + 1], true, "")).slice());
        return;
    }
    if (raw.len == 1) {
        if (word(raw[0], "top bottom")) |v| {
            try out.add("center ");
            try out.add(v);
            return;
        }
        try out.add((try length(raw[0], true, x)).slice());
        try out.add(" center");
        return;
    }
    if (raw.len != 2) return error.Invalid;
    const flipped = word(raw[0], y) != null and word(raw[1], x) != null and
        (word(raw[0], "top bottom") != null or word(raw[1], "left right") != null);
    const a = try length(raw[if (flipped) 1 else 0], true, x);
    const b = try length(raw[if (flipped) 0 else 1], true, y);
    try out.add(a.slice());
    try out.add(" ");
    try out.add(b.slice());
}

fn shapeJoin(out: *Serial, raw: []const []const u8, negative: bool, keyword: []const u8, compact: bool) Fault!void {
    return shapeJoinAt(out, raw, negative, keyword, compact, null);
}
fn shapeJoinAt(out: *Serial, raw: []const []const u8, negative: bool, keywords: []const u8, compact: bool, ctx: ?LengthContext) Fault!void {
    var values: [4]Serial = undefined;
    if (raw.len == 0 or raw.len > values.len) return error.Invalid;
    for (raw, 0..) |token, i| values[i] = try shapeLength(token, negative, keywords, ctx);
    return shapeCompact(out, values[0..raw.len], compact);
}
fn shapeLength(token: []const u8, negative: bool, keywords: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (word(token, keywords)) |key| return one(key);
    return (if (ctx) |c| resolveLength(token, c, !negative, null) else length(token, negative, ""));
}
fn shapeCompact(out: *Serial, values: []const Serial, compact: bool) Fault!void {
    var count = values.len;
    if (compact and count == 4 and same(values[1].slice(), values[3].slice())) count -= 1;
    if (compact and count == 3 and same(values[0].slice(), values[2].slice())) count -= 1;
    if (compact and count == 2 and same(values[0].slice(), values[1].slice())) count -= 1;
    for (values[0..count], 0..) |v, i| {
        if (i != 0) try out.add(" ");
        try out.add(v.slice());
    }
}

fn shapeDelimiter(raw: []const u8, sep: u8) ?usize {
    var depth: usize = 0;
    var quoted: u8 = 0;
    for (raw, 0..) |c, i| {
        if (quoted != 0) {
            if (c == quoted) quoted = 0;
            continue;
        }
        switch (c) {
            '"', '\'' => quoted = c,
            '(' => depth += 1,
            ')' => if (depth > 0) {
                depth -= 1;
            },
            else => if (c == sep and depth == 0) return i,
        }
    }
    return null;
}

fn shapePathNumber(raw: []const u8, i: *usize) Fault!f64 {
    const a = i.*;
    if (i.* < raw.len and (raw[i.*] == '+' or raw[i.*] == '-')) i.* += 1;
    const before = i.*;
    while (i.* < raw.len and std.ascii.isDigit(raw[i.*])) i.* += 1;
    var digits = i.* - before;
    if (i.* < raw.len and raw[i.*] == '.') {
        i.* += 1;
        const after = i.*;
        while (i.* < raw.len and std.ascii.isDigit(raw[i.*])) i.* += 1;
        digits += i.* - after;
    }
    if (digits == 0) return error.Invalid;
    if (i.* < raw.len and (raw[i.*] == 'e' or raw[i.*] == 'E')) {
        i.* += 1;
        if (i.* < raw.len and (raw[i.*] == '+' or raw[i.*] == '-')) i.* += 1;
        const exponent = i.*;
        while (i.* < raw.len and std.ascii.isDigit(raw[i.*])) i.* += 1;
        if (i.* == exponent) return error.Invalid;
    }
    return number(raw[a..i.*]) orelse error.Unsupported;
}

fn shapePath(out: *Serial, body: []const u8) Fault!void {
    var raw = std.mem.trim(u8, body, " \t\r\n");
    if (shapeDelimiter(raw, ',')) |cut| {
        const fill = word(std.mem.trim(u8, raw[0..cut], " \t\r\n"), "evenodd nonzero") orelse return error.Invalid;
        if (same(fill, "evenodd")) try out.add("evenodd, ");
        raw = std.mem.trim(u8, raw[cut + 1 ..], " \t\r\n");
    }
    if (raw.len < 2 or (raw[0] != '"' and raw[0] != '\'') or raw[raw.len - 1] != raw[0]) return error.Invalid;
    if (std.mem.indexOfScalar(u8, raw, '\\') != null) return error.Unsupported;
    const path = raw[1 .. raw.len - 1];
    if (std.mem.indexOfScalar(u8, path, raw[0]) != null) return error.Invalid;
    var i: usize = 0;
    var command: u8 = 0;
    var first = true;
    try out.add("\"");
    while (true) {
        while (i < path.len and std.ascii.isWhitespace(path[i])) i += 1;
        if (i == path.len) break;
        if (std.ascii.isAlphabetic(path[i])) {
            command = path[i];
            i += 1;
        } else if (!first and path[i] == ',' and command != 0) {
            i += 1;
        } else if (command == 0) return error.Invalid;
        const upper = std.ascii.toUpper(command);
        if (first and upper != 'M') return error.Invalid;
        const arity: usize = switch (upper) {
            'M', 'L', 'T' => 2,
            'H', 'V' => 1,
            'S', 'Q' => 4,
            'C' => 6,
            'A' => 7,
            'Z' => 0,
            else => return error.Invalid,
        };
        if (!first) try out.add(" ");
        first = false;
        const label: [1]u8 = .{if (upper == 'Z') 'Z' else command};
        try out.add(&label);
        for (0..arity) |n| {
            while (i < path.len and std.ascii.isWhitespace(path[i])) i += 1;
            if (n != 0 and i < path.len and path[i] == ',') {
                i += 1;
                while (i < path.len and std.ascii.isWhitespace(path[i])) i += 1;
            }
            const flags = upper == 'A' and (n == 3 or n == 4);
            const value = if (flags) blk: {
                if (i == path.len or (path[i] != '0' and path[i] != '1')) return error.Invalid;
                const flag: f64 = @floatFromInt(path[i] - '0');
                i += 1;
                break :blk flag;
            } else try shapePathNumber(path, &i);
            if (upper == 'A' and n < 2 and value < 0) return error.Invalid;
            try out.add(" ");
            try out.num(value);
        }
        if (upper == 'M') command = if (command == 'm') 'l' else 'L';
        if (upper == 'Z') command = 0;
    }
    if (first) return error.Invalid;
    try out.add("\"");
}

// CSS Shapes 2 command grammar; this is a declaration value, not a path
// painter. A segment can use coordinate pairs or positions as specified.
fn shapeCoordinate(out: *Serial, t: []const u8, ctx: ?LengthContext, keywords: []const u8) Fault!void {
    const v = if (word(t, keywords)) |k| try one(k) else if (ctx) |c| try resolveLength(t, c, false, null) else try length(t, true, "");
    try joinPosition(out, v);
}
fn shapeCommandPoint(out: *Serial, t: []const []const u8, relative: bool, ctx: ?LengthContext) Fault!void {
    if (relative) {
        if (t.len != 2) return error.Invalid;
        try shapeCoordinate(out, t[0], ctx, "");
        try shapeCoordinate(out, t[1], ctx, "");
    } else {
        var pos: Serial = .{};
        try shapePosition(&pos, t);
        if (ctx) |c| {
            const p = try computedObjectPosition(pos.slice(), c);
            try joinPosition(out, p);
        } else try joinPosition(out, pos);
    }
}
fn shapeCommandControl(out: *Serial, raw: []const u8, relative: bool, ctx: ?LengthContext) Fault!void {
    const parts = try ShapeParts.read(raw);
    var t = parts.slice();
    var origin: ?[]const u8 = null;
    if (t.len >= 3 and same(t[t.len - 2], "from")) {
        origin = word(t[t.len - 1], "origin start end") orelse return error.Invalid;
        t = t[0 .. t.len - 2];
    }
    // A non-default origin is a translation of a coordinate pair, not a
    // reference box position. Bare <position> uses the default origin.
    if (origin != null and (t.len != 2 or axisOf(t[0]) != null or axisOf(t[1]) != null)) return error.Invalid;
    try shapeCommandPoint(out, t, relative or origin != null, ctx);
    if (origin) |o| if (!same(o, if (relative) "start" else "origin")) {
        try out.add(" from ");
        try out.add(o);
    };
}
fn shapeTailIndex(t: []const []const u8, name: []const u8) ?usize {
    for (t, 0..) |v, i| if (same(v, name)) return i;
    return null;
}
fn shapeCommand(out: *Serial, raw: []const u8, ctx: ?LengthContext) Fault!void {
    if (same(raw, "close")) return out.add("close");
    const parts = try ShapeParts.read(raw);
    const all = parts.slice();
    if (all.len < 3) return error.Invalid;
    const cmd = word(all[0], "move line hline vline curve smooth arc") orelse return error.Invalid;
    const mode = word(all[1], "to by") orelse return error.Invalid;
    const relative = same(mode, "by");
    const t = all[2..];
    try out.add(cmd);
    try out.add(" ");
    try out.add(mode);
    if (word(cmd, "hline vline") != null) {
        if (t.len != 1) return error.Invalid;
        return shapeCoordinate(out, t[0], ctx, if (relative) "" else if (same(cmd, "hline")) "left center right x-start x-end" else "top center bottom y-start y-end");
    }
    if (word(cmd, "move line") != null) return shapeCommandPoint(out, t, relative, ctx);
    if (word(cmd, "curve smooth") != null) {
        const with = shapeTailIndex(t, "with") orelse {
            if (same(cmd, "curve")) return error.Invalid;
            return shapeCommandPoint(out, t, relative, ctx);
        };
        try shapeCommandPoint(out, t[0..with], relative, ctx);
        const source_offset = @intFromPtr(t[with].ptr) - @intFromPtr(raw.ptr) + 4;
        const controls = std.mem.trim(u8, raw[source_offset..], css_space);
        try out.add(" with");
        if (shapeDelimiter(controls, '/')) |i| {
            if (same(cmd, "smooth")) return error.Invalid;
            try shapeCommandControl(out, controls[0..i], relative, ctx);
            try out.add(" /");
            try shapeCommandControl(out, controls[i + 1 ..], relative, ctx);
        } else try shapeCommandControl(out, controls, relative, ctx);
        return;
    }
    const of = shapeTailIndex(t, "of") orelse return error.Invalid;
    try shapeCommandPoint(out, t[0..of], relative, ctx);
    if (of + 1 == t.len) return error.Invalid;
    var i = of + 1;
    try out.add(" of");
    try shapeCoordinate(out, t[i], ctx, "");
    i += 1;
    const flags = "cw ccw small large rotate";
    if (i < t.len and word(t[i], flags) == null) {
        try shapeCoordinate(out, t[i], ctx, "");
        i += 1;
    }
    var sweep: ?[]const u8 = null;
    var size: ?[]const u8 = null;
    var turn: ?Serial = null;
    while (i < t.len) : (i += 1) {
        if (word(t[i], "cw ccw")) |k| {
            if (sweep != null) return error.Invalid;
            sweep = k;
        } else if (word(t[i], "small large")) |k| {
            if (size != null) return error.Invalid;
            size = k;
        } else if (same(t[i], "rotate")) {
            i += 1;
            if (i == t.len or turn != null) return error.Invalid;
            turn = try cssAngleExpression(t[i], ctx);
        } else return error.Invalid;
    }
    if (sweep != null and same(sweep.?, "cw")) try out.add(" cw");
    if (size != null and same(size.?, "large")) try out.add(" large");
    if (turn) |a| {
        const zero = if (cssAngle(a.slice())) |angle| angle.scalar == 0 else false;
        if (!zero) {
            try out.add(" rotate ");
            try out.add(a.slice());
        }
    }
}
fn shapeCommands(body: []const u8, ctx: ?LengthContext, out: *Serial) Fault!void {
    var list: CssList = .{ .rest = body };
    const header = (try list.next()) orelse return error.Invalid;
    const p = try ShapeParts.read(header);
    var h = p.slice();
    if (h.len == 0) return error.Invalid;
    if (word(h[0], "nonzero evenodd")) |fill| {
        if (same(fill, "evenodd")) try out.add("evenodd ");
        h = h[1..];
    }
    if (h.len == 0 or !same(h[0], "from")) return error.Invalid;
    var origin: Serial = .{};
    try shapeCommandPoint(&origin, h[1..], false, ctx);
    try out.add("from");
    try out.add(" ");
    try out.add(origin.slice());
    var count: usize = 0;
    while (try list.next()) |segment| {
        if (count == 48) return error.Unsupported;
        try out.add(", ");
        try shapeCommand(out, segment, ctx);
        count += 1;
    }
    if (count == 0) return error.Invalid;
}
fn shapeFunction(raw: []const u8) Fault!Serial {
    return shapeFunctionAt(raw, null);
}
fn shapeFunctionAt(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const open = std.mem.indexOfScalar(u8, raw, '(') orelse return error.Invalid;
    if (raw.len <= open + 1 or raw[raw.len - 1] != ')') return error.Invalid;
    const name = word(raw[0..open], "circle ellipse inset polygon rect xywh path shape") orelse
        return if (word(raw[0..open], "shape url image image-set cross-fade linear-gradient repeating-linear-gradient radial-gradient repeating-radial-gradient conic-gradient repeating-conic-gradient element var env") != null) error.Unsupported else error.Invalid;
    const body = raw[open + 1 .. raw.len - 1];
    var out: Serial = .{};
    try out.add(if (ctx != null and word(name, "rect xywh") != null) "inset" else name);
    try out.add("(");
    if (same(name, "shape")) {
        try shapeCommands(body, ctx, &out);
    } else if (same(name, "path")) {
        try shapePath(&out, body);
    } else if (same(name, "polygon")) {
        var rest = body;
        var n: usize = 0;
        if (shapeDelimiter(rest, ',')) |k| {
            const lead = try ShapeParts.read(rest[0..k]);
            const t = lead.slice();
            const fill = if (t.len != 0) word(t[0], "nonzero evenodd") else null;
            const off: usize = if (fill == null) 0 else 1;
            const rounded = off < t.len and same(t[off], "round");
            if (fill != null or rounded) {
                if (rounded and t.len != off + 2 or !rounded and t.len != off) return error.Invalid;
                if (fill != null and same(fill.?, "evenodd")) {
                    try out.add("evenodd");
                    n = 1;
                }
                if (rounded) {
                    const r = try shapeLength(t[off + 1], false, "", ctx);
                    if (std.mem.indexOfScalar(u8, r.slice(), '%') != null) return error.Invalid;
                    if (!same(r.slice(), "0px")) {
                        if (n != 0) try out.add(" ");
                        try out.add("round ");
                        try out.add(r.slice());
                        n = 1;
                    }
                }
                rest = rest[k + 1 ..];
            }
        }
        while (true) {
            const k = shapeDelimiter(rest, ',');
            const p = try ShapeParts.read(if (k) |j| rest[0..j] else rest);
            if (p.len != 2) return error.Invalid;
            if (n != 0) try out.add(", ");
            try shapeJoinAt(&out, p.slice(), true, "", false, ctx);
            n += 1;
            if (k) |j| {
                rest = rest[j + 1 ..];
            } else break;
        }
    } else if (same(name, "circle") or same(name, "ellipse")) {
        const parts = try ShapeParts.read(body);
        const t = parts.slice();
        var split = t.len;
        for (t, 0..) |piece, i| if (same(piece, "at")) {
            split = i;
            break;
        };
        const n: usize = if (same(name, "circle")) 1 else 2;
        if (split != 0 and split != n) return error.Invalid;
        const sizes = t[0..split];
        const omit = sizes.len == 0 or (same(sizes[0], "closest-side") and (n == 1 or same(sizes[1], "closest-side")));
        if (!omit) try shapeJoinAt(&out, sizes, false, "closest-side farthest-side closest-corner farthest-corner", false, ctx);
        if (split < t.len) {
            if (!omit) try out.add(" ");
            try out.add("at ");
            if (ctx) |c| {
                var symbolic: Serial = .{};
                try shapePosition(&symbolic, t[split + 1 ..]);
                const pos = try computedObjectPosition(symbolic.slice(), c);
                try out.add(pos.slice());
            } else try shapePosition(&out, t[split + 1 ..]);
        }
    } else {
        const tokens = try ShapeParts.read(body);
        const t = tokens.slice();
        var split = t.len;
        for (t, 0..) |piece, i| if (same(piece, "round")) {
            split = i;
            break;
        };
        const inset = same(name, "inset");
        if (!inset and split != 4) return error.Invalid;
        if (!inset and ctx != null) {
            const c = ctx.?;
            var edges: [4]Serial = undefined;
            if (same(name, "xywh")) {
                const x = try shapeLength(t[0], true, "", c);
                const y = try shapeLength(t[1], true, "", c);
                const w = try shapeLength(t[2], false, "", c);
                const h = try shapeLength(t[3], false, "", c);
                edges = .{ y, try invertedShapeEdge(x, w, c), try invertedShapeEdge(y, h, c), x };
            } else {
                const top = try shapeLength(t[0], true, "auto", c);
                const right = try shapeLength(t[1], true, "auto", c);
                const bottom = try shapeLength(t[2], true, "auto", c);
                const left = try shapeLength(t[3], true, "auto", c);
                edges = .{
                    if (same(top.slice(), "auto")) try one("0%") else top,
                    try invertedShapeEdge(right, null, c),
                    try invertedShapeEdge(bottom, null, c),
                    if (same(left.slice(), "auto")) try one("0%") else left,
                };
            }
            try shapeCompact(&out, &edges, true);
        } else if (same(name, "xywh")) {
            try shapeJoin(&out, t[0..2], true, "", false);
            try out.add(" ");
            try shapeJoin(&out, t[2..4], false, "", false);
        } else try shapeJoinAt(&out, t[0..split], true, if (inset) "" else "auto", inset, ctx);
        if (split < t.len) {
            var byte: usize = 0;
            var ws: []const u8 = body;
            for (body, 0..) |_, i| {
                if (std.mem.startsWith(u8, body[i..], t[split]) and (i == 0 or std.ascii.isWhitespace(body[i - 1]))) {
                    byte = i + t[split].len;
                    break;
                }
            }
            if (byte == 0) return error.Unsupported;
            ws = body[byte..];
            var horiz: Serial = .{};
            var vert: Serial = .{};
            if (shapeDelimiter(ws, '/')) |j| {
                const v = try ShapeParts.read(ws[j + 1 ..]);
                try shapeJoinAt(&vert, v.slice(), false, "", true, ctx);
                ws = ws[0..j];
            }
            const h = try ShapeParts.read(ws);
            try shapeJoinAt(&horiz, h.slice(), false, "", true, ctx);
            if (!same(horiz.slice(), "0px") or (vert.len != 0 and !same(vert.slice(), "0px"))) {
                try out.add(" round ");
                try out.add(horiz.slice());
                if (vert.len != 0 and !same(horiz.slice(), vert.slice())) {
                    try out.add(" / ");
                    try out.add(vert.slice());
                }
            }
        }
    }
    try out.add(")");
    return out;
}

fn invertedShapeEdge(edge: Serial, size: ?Serial, ctx: LengthContext) Fault!Serial {
    if (same(edge.slice(), "auto")) return one("0%");
    var math = try one("calc(100% - ");
    try math.add(edge.slice());
    if (size) |n| {
        try math.add(" - ");
        try math.add(n.slice());
    }
    try math.add(")");
    return resolveLength(math.slice(), ctx, false, null);
}
fn shapeProperty(prop: Property, raw: []const u8) Fault!Serial {
    return shapePropertyAt(prop, raw, null);
}
fn shapePropertyAt(prop: Property, raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const trimmed = std.mem.trim(u8, raw, css_space);
    var auto_closed: Serial = .{};
    const body_text = if (std.ascii.startsWithIgnoreCase(trimmed, "shape(")) blk: {
        auto_closed = try finishTransformMath(trimmed);
        break :blk auto_closed.slice();
    } else raw;
    const parts = try ShapeParts.read(body_text);
    const t = parts.slice();
    if (t.len == 1) if (word(t[0], "none inherit initial unset revert revert-layer")) |key| return one(key);
    if (t.len == 0 or t.len > 2) return error.Invalid;
    if (same(prop.name, "object-view-box")) {
        if (t.len != 1 or (trackFunction(t[0], "inset") == null and trackFunction(t[0], "rect") == null and trackFunction(t[0], "xywh") == null)) return error.Invalid;
        return shapeFunctionAt(t[0], ctx);
    }
    const geometry = if (same(prop.name, "shape-outside"))
        "margin-box border-box padding-box content-box half-border-box"
    else
        "margin-box border-box padding-box content-box fill-box stroke-box view-box half-border-box";
    var box: ?[]const u8 = null;
    var body: ?Serial = null;
    for (t) |item| {
        if (word(item, geometry)) |keyword| {
            if (box != null) return error.Invalid;
            box = keyword;
        } else {
            if (body != null) return error.Invalid;
            body = try shapeFunctionAt(item, ctx);
        }
    }
    if (body) |b| {
        var result = b;
        const omit = if (same(prop.name, "shape-outside")) "margin-box" else "border-box";
        if (box) |k| if (!same(k, omit)) {
            try result.add(" ");
            try result.add(k);
        };
        return result;
    }
    return one(box orelse return error.Invalid);
}

fn contain(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1) if (word(tokens[0], "none strict content")) |w| return one(w);
    const opts = [_][]const u8{ "size", "inline-size", "layout", "style", "paint" };
    var bits: [opts.len]bool = @splat(false);
    for (tokens) |token| {
        for (opts, 0..) |item, i| {
            if (same(item, token)) {
                if (bits[i]) return error.Invalid;
                bits[i] = true;
                break;
            }
        } else return error.Invalid;
    }
    if (bits[0] and bits[1]) return error.Invalid;
    var out: Serial = .{};
    for (opts, bits) |item, use| if (use) {
        if (out.len != 0) try out.add(" ");
        try out.add(item);
    };
    return out;
}

fn gridFlow(tokens: []const []const u8) Fault!Serial {
    var axis: ?[]const u8 = null;
    var dense = false;
    for (tokens) |token| {
        if (word(token, "row column")) |w| {
            if (axis != null) return error.Invalid;
            axis = w;
        } else if (same(token, "dense")) {
            if (dense) return error.Invalid;
            dense = true;
        } else return error.Invalid;
    }
    if (!dense) return one(axis orelse "row");
    return one(if (axis != null and same(axis.?, "column")) "column dense" else "dense");
}

fn positiveInteger(raw: []const u8, auto: bool) Fault!Serial {
    const parsed = try integer(raw, auto);
    if (same(parsed.slice(), "auto")) return parsed;
    if (number(parsed.slice())) |n| {
        if (n < 1) return error.Invalid;
    }
    return parsed;
}

fn noPercentLength(raw: []const u8, ctx: ?LengthContext, alternatives: []const u8) Fault!Serial {
    if (word(raw, alternatives)) |w| return one(w);
    const parsed = try length(raw, false, "");
    if (std.mem.indexOfScalar(u8, parsed.slice(), '%') != null) return error.Invalid;
    return if (ctx) |context| resolveLength(raw, context, true, null) else parsed;
}

fn columnLength(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    return noPercentLength(raw, ctx, "auto");
}

fn canonicalIntrinsicResolved(value: Serial) Fault!Serial {
    // Length math may finish one or two ULPs away from a short CSS
    // decimal. Remove only this numerical noise at the intrinsic
    // serialization boundary; preserve genuinely finer precision.
    const raw = value.slice();
    if (!std.mem.endsWith(u8, raw, "px")) return value;
    const n = number(raw[0 .. raw.len - 2]) orelse return value;
    if (!std.math.isFinite(n) or @abs(n) > 1e6) return value;
    const nearest = @round(n * 1e6) / 1e6;
    if (@abs(n - nearest) > 4 * std.math.floatEps(f64) * @abs(n)) return value;
    var out: Serial = .{};
    try out.num(nearest);
    try out.add("px");
    return out;
}

fn intrinsicAxes(tokens: []const []const u8, shorthand: bool, context: ?LengthContext) Fault![2]Serial {
    var values: [2]Serial = undefined;
    var count: usize = 0;
    var cursor: usize = 0;
    while (cursor < tokens.len) {
        if (count == (if (shorthand) @as(usize, 2) else 1)) return error.Invalid;
        var value: Serial = .{};
        if (same(tokens[cursor], "auto")) {
            try value.add("auto ");
            cursor += 1;
            if (cursor == tokens.len) return error.Invalid;
        }
        const length_value = try noPercentLength(tokens[cursor], context, "none");
        try value.add((if (context != null) try canonicalIntrinsicResolved(length_value) else length_value).slice());
        values[count] = value;
        count += 1;
        cursor += 1;
    }
    if (count == 0) return error.Invalid;
    if (count == 1) values[1] = values[0];
    return values;
}

pub fn intrinsicSizeAxes(raw: []const u8, shorthand: bool, context: ?LengthContext) Fault![2]Serial {
    var parser: Tokens = .{ .raw = raw };
    var tokens: [4][]const u8 = undefined;
    var count: usize = 0;
    while (parser.next() catch return error.Unsupported) |part| {
        if (count == tokens.len) return error.Invalid;
        tokens[count] = part;
        count += 1;
    }
    return intrinsicAxes(tokens[0..count], shorthand, context);
}

/// Shared specified/computed serialization for the width/count/height shorthand.
fn serializeIntrinsic(axes: [2]Serial) Fault!Serial {
    var out = axes[0];
    if (!sameSerial(axes[0], axes[1])) {
        try out.add(" ");
        try out.add(axes[1].slice());
    }
    return out;
}

fn intrinsicTokens(tokens: []const []const u8, shorthand: bool, context: ?LengthContext) Fault!Serial {
    return serializeIntrinsic(try intrinsicAxes(tokens, shorthand, context));
}

pub fn intrinsicSize(raw: []const u8, shorthand: bool, context: LengthContext) Fault!Serial {
    return serializeIntrinsic(try intrinsicSizeAxes(raw, shorthand, context));
}

pub fn columnsValue(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const separator = shapeDelimiter(raw, '/');
    const front = if (separator) |i| raw[0..i] else raw;
    var it: Tokens = .{ .raw = front };
    var width: ?Serial = null;
    var count: ?Serial = null;
    var auto_count: usize = 0;
    var terms: usize = 0;
    while (it.next() catch return error.Unsupported) |part| {
        terms += 1;
        if (terms > 2) return error.Invalid;
        if (same(part, "auto")) {
            auto_count += 1;
            continue;
        }
        if (positiveInteger(part, false)) |integer_value| {
            if (count != null) return error.Invalid;
            if (ctx) |context| {
                const n = try numeric(part, context);
                var resolved: Serial = .{};
                try resolved.num(@max(1, @floor(n + 0.5)));
                count = resolved;
            } else count = integer_value;
        } else |err| {
            if (err == error.Unsupported) return err;
            if (width != null) return error.Invalid;
            width = try columnLength(part, ctx);
        }
    }
    if (terms == 0 or auto_count + @intFromBool(width != null) + @intFromBool(count != null) != terms) return error.Invalid;
    var out: Serial = .{};
    if (width) |value| try out.add(value.slice());
    if (count) |value| {
        if (out.len != 0) try out.add(" ");
        try out.add(value.slice());
    }
    if (out.len == 0) try out.add("auto");
    if (separator) |pos| {
        var right: Tokens = .{ .raw = raw[pos + 1 ..] };
        const part = (right.next() catch return error.Unsupported) orelse return error.Invalid;
        if ((right.next() catch return error.Unsupported) != null) return error.Invalid;
        const height = try columnLength(part, ctx);
        if (!same(height.slice(), "auto")) {
            try out.add(" / ");
            try out.add(height.slice());
        }
    }
    return out;
}

fn pageName(raw: []const u8) Fault!Serial {
    if (same(raw, "auto")) return one("auto");
    if (same(raw, "default") or same(raw, "-")) return error.Invalid;
    for (raw, 0..) |c, i| {
        if (c >= 0x80 or c == '\\') return error.Unsupported;
        if (std.ascii.isAlphabetic(c) or c == '_' or c == '-') continue;
        if (std.ascii.isDigit(c) and i != 0 and !(i == 1 and raw[0] == '-')) continue;
        return error.Invalid;
    }
    return one(raw);
}

fn logicalSpacing(name: []const u8, values: []const []const u8) Fault!Serial {
    const group = spaced(name) orelse return error.Unsupported;
    if (values.len > group.arity) return error.Invalid;
    var result: [2]Serial = undefined;
    for (values, 0..) |value, i| {
        if (group.no_percent) try noPercent(value);
        result[i] = try length(value, group.negative, if (group.auto) "auto" else "");
    }
    return if (values.len == 1) result[0] else collapsePair(result[0], result[1]);
}

fn spaced(name: []const u8) ?struct { arity: usize, negative: bool, auto: bool, no_percent: bool } {
    const roots = [_]struct { []const u8, bool, bool, bool }{
        .{ "margin", true, true, false },          .{ "padding", false, false, false },
        .{ "inset", true, true, false },           .{ "scroll-margin", true, false, true },
        .{ "scroll-padding", false, true, false },
    };
    for (roots) |item| {
        if (name.len <= item[0].len or !same(name[0..item[0].len], item[0])) continue;
        const tail = name[item[0].len..];
        const n: usize = if (word(tail, "-block -inline") != null) 2 else if (word(tail, "-block-start -block-end -inline-start -inline-end") != null) 1 else continue;
        return .{ .arity = n, .negative = item[1], .auto = item[2], .no_percent = item[3] };
    }
    return null;
}

fn collapsePair(a: Serial, b: Serial) Fault!Serial {
    var out = a;
    if (!sameSerial(a, b)) {
        try out.add(" ");
        try out.add(b.slice());
    }
    return out;
}

fn tokenList(raw: []const u8, out: *[8][]const u8) Fault!usize {
    var lexer: Tokens = .{ .raw = raw };
    var count: usize = 0;
    while (lexer.next() catch return error.Unsupported) |tok| {
        if (count == out.len) return error.Unsupported;
        out[count] = tok;
        count += 1;
    }
    if (count == 0) return error.Invalid;
    return count;
}

fn ratioValue(raw: []const u8) Fault!Serial {
    var lhs = raw;
    var rhs: ?[]const u8 = null;
    if (shapeDelimiter(raw, '/')) |i| {
        lhs = raw[0..i];
        rhs = raw[i + 1 ..];
    }
    var has_auto = false;
    var numbers: [2]?Serial = @splat(null);
    for ([_]?[]const u8{ lhs, rhs }, 0..) |maybe, i| {
        const half = maybe orelse continue;
        var slots: [8][]const u8 = undefined;
        const count = try tokenList(half, &slots);
        for (slots[0..count]) |tok| {
            if (same(tok, "auto")) {
                if (has_auto) return error.Invalid;
                has_auto = true;
                continue;
            }
            if (numbers[i] != null) return error.Invalid;
            var serial: Serial = .{};
            if (try calc(tok)) |e| {
                if (e.tag != .number) return error.Invalid;
                try e.emit(&serial, true);
            } else {
                const n = number(tok) orelse return if (deferred(tok)) error.Unsupported else error.Invalid;
                if (n < 0) return error.Invalid;
                try serial.num(n);
            }
            numbers[i] = serial;
        }
    }
    if (numbers[0] == null) return if (has_auto and rhs == null) one("auto") else error.Invalid;
    if (rhs != null and numbers[1] == null) return error.Invalid;
    var out: Serial = .{};
    if (has_auto) try out.add("auto ");
    try out.add(numbers[0].?.slice());
    try out.add(" / ");
    if (numbers[1]) |n| try out.add(n.slice()) else try out.add("1");
    return out;
}

fn graphicLayers(name: []const u8, raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const trimmed = std.mem.trim(u8, raw, " \t\r\n\x0c");
    if (word(trimmed, "initial inherit unset revert revert-layer")) |css_wide| return one(css_wide);
    var remaining = raw;
    var out: Serial = .{};
    for (0..16) |_| {
        const next = shapeDelimiter(remaining, ',');
        const item = if (next) |i| remaining[0..i] else remaining;
        var slots: [8][]const u8 = undefined;
        const tokens = slots[0..try tokenList(item, &slots)];
        const layer = try graphicLayer(name, tokens, ctx);
        if (out.len != 0) try out.add(", ");
        try out.add(layer.slice());
        remaining = if (next) |i| remaining[i + 1 ..] else return out;
    }
    return error.Unsupported;
}

fn graphicLayer(name: []const u8, tokens: []const []const u8, ctx: ?LengthContext) Fault!Serial {
    if (tokens.len > 2) return error.Invalid;
    if (word(name, "background-clip background-origin mask-clip mask-origin") != null) {
        const shared = "border-box padding-box content-box";
        const extra: []const u8 = if (same(name, "background-clip")) " text border-area" else if (same(name, "mask-clip")) " fill-box stroke-box view-box no-clip" else if (same(name, "mask-origin")) " fill-box stroke-box view-box" else "";
        if (tokens.len == 1) return one(word(tokens[0], shared) orelse word(tokens[0], extra) orelse return error.Invalid);
        if (same(name, "background-clip") and ((same(tokens[0], "text") and same(tokens[1], "border-area")) or
            (same(tokens[1], "text") and same(tokens[0], "border-area")))) return one("border-area text");
        return error.Invalid;
    }
    if (word(name, "background-repeat mask-repeat") != null) {
        if (tokens.len == 1) if (word(tokens[0], "repeat-x repeat-y")) |t| return one(t);
        const grammar = "repeat no-repeat space round";
        const a = word(tokens[0], grammar) orelse return error.Invalid;
        const b = word(tokens[tokens.len - 1], grammar) orelse return error.Invalid;
        if (same(a, "repeat") and same(b, "no-repeat")) return one("repeat-x");
        if (same(b, "repeat") and same(a, "no-repeat")) return one("repeat-y");
        return collapsePair(try one(a), try one(b));
    }
    if (tokens.len == 1) if (word(tokens[0], "cover contain")) |t| return one(t);
    var out: Serial = .{};
    for (0..2) |i| {
        const raw = if (i < tokens.len) tokens[i] else "auto";
        const parsed = if (same(raw, "auto")) try one("auto") else if (ctx) |c| try resolveLength(raw, c, true, null) else try length(raw, false, "");
        if (i == 1 and same(out.slice(), "auto") and same(parsed.slice(), "auto")) return out;
        if (i != 0) try out.add(" ");
        try out.add(parsed.slice());
    }
    return out;
}

pub fn computedGraphicLayers(name: []const u8, raw: []const u8, ctx: LengthContext) Fault!Serial {
    return graphicLayers(name, raw, ctx);
}

fn decorationInsets(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "auto")) return one("auto");
    if (tokens.len > 2) return error.Invalid;
    const a = try length(tokens[0], true, "");
    return if (tokens.len == 1) a else collapsePair(a, try length(tokens[1], true, ""));
}

fn aestheticTranslate(tokens: []const []const u8, context: ?LengthContext) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "none")) return one("none");
    if (tokens.len > 3) return error.Invalid;
    var out: Serial = .{};
    var values: [3]Serial = undefined;
    for (tokens, 0..) |tok, i| {
        if (i == 2) try noPercent(tok);
        values[i] = if (context) |c| try resolveLength(tok, c, false, null) else try length(tok, true, "");
    }
    var n = tokens.len;
    while (n > 1 and same(values[n - 1].slice(), "0px")) n -= 1;
    for (values[0..n], 0..) |v, i| {
        if (i != 0) try out.add(" ");
        try out.add(v.slice());
    }
    return out;
}

const border_styles = BorderGrammar.styles;
const border_widths = "thin medium thick";

const BorderProperty = struct { kind: Kind, count: usize };

// Only physical scroll edges here; logical sides have their existing grammar.
const ScrollSpacing = struct { margin: bool, count: usize };

fn scrollSpacingProperty(name: []const u8) ?ScrollSpacing {
    for ([_][]const u8{ "scroll-margin", "scroll-padding" }, 0..) |prefix, i| {
        if (!std.ascii.startsWithIgnoreCase(name, prefix)) continue;
        const rest = name[prefix.len..];
        if (rest.len == 0) return .{ .margin = i == 0, .count = 4 };
        if (word(rest, "-top -right -bottom -left") != null) return .{ .margin = i == 0, .count = 1 };
    }
    return null;
}

fn scrollSpacing(shape: ScrollSpacing, tokens: []const []const u8, ctx: ?LengthContext) Fault!Serial {
    if (tokens.len > shape.count) return error.Invalid;
    var values: [4]Serial = undefined;
    for (tokens, 0..) |token, i| {
        if (!shape.margin and same(token, "auto")) {
            values[i] = try one("auto");
            continue;
        }
        if (shape.margin) try noPercent(token);
        values[i] = if (ctx) |c| try resolveLength(token, c, !shape.margin, null) else try length(token, shape.margin, "");
    }
    return emitSides(values[0..tokens.len], true);
}

pub fn computedScrollSpacing(name: []const u8, raw: []const u8, ctx: LengthContext) Fault!Serial {
    var storage: [8][]const u8 = undefined;
    return scrollSpacing(scrollSpacingProperty(name) orelse return error.Unsupported, try valueTokens(raw, &storage), ctx);
}

pub fn computeClipRect(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords ++ " auto")) |kw| return one(kw);
    if (deferred(raw) and !std.ascii.startsWithIgnoreCase(std.mem.trim(u8, raw, css_space), "rect(")) return error.Unsupported;
    const text = std.mem.trim(u8, raw, css_space);
    if (!std.ascii.startsWithIgnoreCase(text, "rect(") or !std.mem.endsWith(u8, text, ")")) return error.Invalid;
    const body = text[5 .. text.len - 1];
    var values: [4]Serial = undefined;
    var n: usize = 0;
    if (shapeDelimiter(body, ',') != null) {
        var list: CssList = .{ .rest = body };
        while (try list.next()) |part| {
            if (n == values.len) return error.Invalid;
            values[n] = try clipEdge(part, ctx);
            n += 1;
        }
    } else {
        var storage: [8][]const u8 = undefined;
        const tokens = try valueTokens(body, &storage);
        if (tokens.len != values.len) return error.Invalid;
        for (tokens, 0..) |part, i| values[i] = try clipEdge(part, ctx);
        n = values.len;
    }
    if (n != values.len) return error.Invalid;
    var out = try one("rect(");
    for (&values, 0..) |*part, i| {
        if (i != 0) try out.add(", ");
        try out.add(part.slice());
    }
    try out.add(")");
    return out;
}

fn clipEdge(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    try noPercent(raw);
    if (same(raw, "auto")) return one("auto");
    return if (ctx) |c| resolveLength(raw, c, false, null) else length(raw, true, "");
}

fn anchorScope(name: []const u8, raw: []const u8) Fault!Serial {
    const text = std.mem.trim(u8, raw, css_space);
    if (word(text, common_keywords ++ " none")) |kw| return one(kw);
    if (same(name, "anchor-scope") and same(text, "all")) return one("all");
    var list: CssList = .{ .rest = text };
    var out: Serial = .{};
    while (try list.next()) |part| {
        if (deferred(part)) return error.Unsupported;
        if (part.len < 2 or !std.mem.startsWith(u8, part, "--") or !nameWord(part)) return error.Invalid;
        if (out.len != 0) try out.add(", ");
        try out.add(part);
    }
    return out;
}

fn parseTextDecoration(tokens: []const []const u8) Fault![4]Serial {
    var line_storage: [4][]const u8 = undefined;
    var line_count: usize = 0;
    var line_end: ?usize = null;
    var style: ?[]const u8 = null;
    var thickness: ?Serial = null;
    var color: ?Serial = null;
    for (tokens, 0..) |token, i| {
        if (word(token, "none blink underline overline line-through spelling-error grammar-error")) |line| {
            if (line_count == line_storage.len) return error.Invalid;
            if (line_end) |end| if (i != end) return error.Invalid;
            line_storage[line_count] = line;
            line_count += 1;
            line_end = i + 1;
        } else if (word(token, "solid double dotted dashed wavy")) |sty| {
            if (style != null) return error.Invalid;
            style = sty;
        } else if (length(token, false, "auto from-font")) |size| {
            if (thickness != null) return error.Invalid;
            thickness = size;
        } else |fault| {
            if (color != null) return error.Invalid;
            // Functional colors belong to color(), rgb(), etc.; the length
            // syntax only owns calc/min/max/clamp and their deferred values.
            if (fault == error.Unsupported and (std.ascii.startsWithIgnoreCase(token, "calc(") or std.ascii.startsWithIgnoreCase(token, "min(") or std.ascii.startsWithIgnoreCase(token, "max(") or std.ascii.startsWithIgnoreCase(token, "clamp("))) return fault;
            color = try colorToken(token);
        }
    }
    return .{
        if (line_count == 0) try one("none") else try groupedWords("text-decoration-line", line_storage[0..line_count]),
        thickness orelse try one("auto"),
        try one(style orelse "solid"),
        color orelse try one("currentcolor"),
    };
}

pub const text_decoration_longhands = [_][]const u8{ "text-decoration-line", "text-decoration-thickness", "text-decoration-style", "text-decoration-color" };
pub fn textDecorationComponents(raw: []const u8) Fault![4]Serial {
    const parts = try ShapeParts.read(raw);
    if (parts.slice().len == 0) return error.Invalid;
    return parseTextDecoration(parts.slice());
}

/// Compute the shorthand's native canonical components in the element
/// context. Keep the currentcolor token for equivalent initial omission;
/// an explicit sRGB color is not the initial token even if RGB coincides.
pub fn computedTextDecoration(raw: []const u8, ctx: LengthContext) Fault!Serial {
    var parts = try textDecorationComponents(raw);
    if (word(parts[1].slice(), "auto from-font") == null)
        parts[1] = try resolveLength(parts[1].slice(), ctx, false, null);
    if (!same(parts[3].slice(), "currentcolor")) {
        const colors = @import("color_cssom.zig");
        parts[3] = switch (colors.computed(parts[3].slice(), .{
            .current = ctx.current_color,
            .font_px = ctx.em,
            .scheme = ctx.filter_color_scheme,
        })) {
            .valid => |v| try one(v.slice()),
            .invalid => return error.Invalid,
            .unsupported => return error.Unsupported,
        };
    }
    var out: Serial = .{};
    for (parts, [_][]const u8{ "none", "auto", "solid", "currentcolor" }) |part, initial|
        if (!same(part.slice(), initial)) try joinPosition(&out, part);
    return if (out.len == 0) one("none") else out;
}

fn textDecoration(tokens: []const []const u8) Fault!Serial {
    const parts = try parseTextDecoration(tokens);
    var out: Serial = .{};
    for (parts, [_][]const u8{ "none", "auto", "solid", "currentcolor" }) |part, initial| {
        if (!same(part.slice(), initial)) try joinPosition(&out, part);
    }
    return if (out.len == 0) one("none") else out;
}

fn hyphenCharacter(raw: []const u8) Fault!Serial {
    const text = std.mem.trim(u8, raw, css_space);
    if (word(text, common_keywords ++ " auto")) |kw| return one(kw);
    if (std.ascii.startsWithIgnoreCase(text, "var(") or std.ascii.startsWithIgnoreCase(text, "env(")) return error.Unsupported;
    var consumed: usize = 0;
    const decoded = try decodeQuoted(text, &consumed);
    if (consumed != text.len) return error.Invalid;
    var out: Serial = .{};
    try emitQuoted(&out, decoded.slice());
    return out;
}

fn physicalBorder(name: []const u8) ?BorderProperty {
    const root = "border";
    if (!std.ascii.startsWithIgnoreCase(name, root)) return null;
    var tail = name[root.len..];
    var count: usize = 4;
    for ([_][]const u8{ "-top", "-right", "-bottom", "-left" }) |side| {
        if (!std.ascii.startsWithIgnoreCase(tail, side)) continue;
        tail = tail[side.len..];
        count = 1;
        break;
    }
    const kind: Kind = if (tail.len == 0) .border_short else if (same(tail, "-width")) .border_axis_width else if (same(tail, "-style")) .border_axis_style else if (same(tail, "-color")) .border_axis_color else return null;
    return .{ .kind = kind, .count = count };
}

fn fontAlternates(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "normal")) return one("normal");
    const forms = [_][]const u8{ "stylistic", "historical-forms", "styleset", "character-variant", "swash", "ornaments", "annotation" };
    var group: [forms.len]?Serial = @splat(null);
    for (tokens) |token| {
        const open = std.mem.indexOfScalar(u8, token, '(');
        const name = token[0 .. open orelse token.len];
        const i = for (forms, 0..) |form, j| {
            if (same(form, name)) break j;
        } else return error.Invalid;
        if (group[i] != null) return error.Invalid;
        if (i == 1) {
            if (open != null) return error.Invalid;
            group[i] = try one(forms[i]);
            continue;
        }
        const start = open orelse return error.Invalid;
        if (token[token.len - 1] != ')') return error.Invalid;
        var args = std.mem.splitScalar(u8, token[start + 1 .. token.len - 1], ',');
        var value = try one(forms[i]);
        try value.add("(");
        var count: usize = 0;
        while (args.next()) |raw| {
            if (count != 0 and i != 2 and i != 3) return error.Invalid;
            const arg = std.mem.trim(u8, raw, " \r\n\t\x0c");
            if (!nameWord(arg) or word(arg, "inherit initial unset revert revert-layer default") != null) return error.Invalid;
            if (count != 0) try value.add(", ");
            try value.add(arg);
            count += 1;
        }
        try value.add(")");
        group[i] = value;
    }
    var out: Serial = .{};
    for (group) |maybe| if (maybe) |value| {
        if (out.len != 0) try out.add(" ");
        try out.add(value.slice());
    };
    return out;
}

fn logicalBorder(name: []const u8) ?BorderProperty {
    for ([_][]const u8{ "border-block", "border-inline" }) |root| {
        if (name.len < root.len or !same(name[0..root.len], root)) continue;
        const rem = name[root.len..];
        if (rem.len == 0 or word(rem, "-start -end") != null) return .{ .kind = .border_short, .count = 1 };
        const start = std.ascii.startsWithIgnoreCase(rem, "-start-");
        const end = std.ascii.startsWithIgnoreCase(rem, "-end-");
        const tail = rem[if (start) @as(usize, 6) else if (end) 4 else 0..];
        const kind: Kind =
            if (same(tail, "-style")) .border_axis_style else if (same(tail, "-width")) .border_axis_width else if (same(tail, "-color")) .border_axis_color else return null;
        return .{ .kind = kind, .count = if (start or end) 1 else 2 };
    }
    return null;
}

fn colorToken(raw: []const u8) Fault!Serial {
    return switch (@import("color_cssom.zig").specified(raw)) {
        .valid => |s| one(s.slice()),
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
}

fn borderComponent(kind: Kind, raw: []const u8) Fault!Serial {
    return switch (kind) {
        .border_axis_style => one(word(raw, border_styles) orelse return error.Invalid),
        .border_axis_width => noPercentLength(raw, null, border_widths),
        .border_axis_color => colorToken(raw),
        else => unreachable,
    };
}

const border_codec: BorderSyntax.Codec = .{
    .tokenise = valueTokens,
    .make = one,
    .width = mixedBorderWidth,
    .color = colorToken,
};
fn mixedBorderWidth(raw: []const u8) Fault!Serial {
    return borderComponent(.border_axis_width, raw);
}
pub fn borderShorthandParts(raw: []const u8) Fault![3]Serial {
    return (try BorderSyntax.parseRaw(raw, common_keywords, border_codec)).withInitials(border_codec);
}
fn borderShort(tokens: []const []const u8, name: []const u8) Fault!Serial {
    const parts = try BorderSyntax.parseTokens(tokens, if (same(name, "outline")) .outline else .border, border_codec);
    var width = parts.width;
    var style = parts.style;
    var color = parts.color;
    var out: Serial = .{};
    if (same(name, "column-rule") and width != null and style != null and color != null and
        same(width.?.slice(), "medium") and same(color.?.slice(), "currentcolor"))
    {
        return if (same(style.?.slice(), "none")) width.? else style.?;
    }
    if (physicalBorder(name) != null) {
        if (width != null and same(width.?.slice(), "medium")) width = null;
        if (style != null and same(style.?.slice(), "none")) style = null;
        if (color != null and same(color.?.slice(), "currentcolor")) color = null;
        // CSSOM can serialize an accepted all-default shorthand as an empty
        // string. The standalone declaration probe cannot round-trip that
        // string (setting an empty value removes the declaration).
        if (width == null and style == null and color == null) return error.Unsupported;
    }
    const slices = if (same(name, "outline")) [_]?Serial{ color, style, width } else [_]?Serial{ width, style, color };
    for (slices) |maybe| if (maybe) |value| {
        if (out.len != 0) try out.add(" ");
        try out.add(value.slice());
    };
    return out;
}

fn shadows(raw: []const u8, allows_spread: bool) Fault!Serial {
    return shadowList(raw, allows_spread, null, false);
}

/// Shadow lengths compute at the declaration; the currentcolor reference
/// survives inheritance and is resolved on the element exposed by CSSOM.
pub fn computedShadows(raw: []const u8, allows_spread: bool, ctx: LengthContext, resolve_current: bool) Fault!Serial {
    return shadowList(raw, allows_spread, ctx, resolve_current);
}

fn shadowList(raw: []const u8, allows_spread: bool, ctx: ?LengthContext, resolve_current: bool) Fault!Serial {
    const input = std.mem.trim(u8, raw, " \t\r\n\x0c");
    if (word(input, "none inherit initial unset revert revert-layer")) |wide| return one(wide);
    var out: Serial = .{};
    var remaining = input;
    for (0..16) |_| {
        const comma = shapeDelimiter(remaining, ',');
        const item = if (comma) |i| remaining[0..i] else remaining;
        var tokens: [8][]const u8 = undefined;
        var lexer: Tokens = .{ .raw = item };
        var count: usize = 0;
        while (lexer.next() catch return error.Unsupported) |tok| {
            if (count == tokens.len) return error.Invalid;
            tokens[count] = tok;
            count += 1;
        }
        var lengths: [4]Serial = undefined;
        var n: usize = 0;
        var after_lengths = false;
        var inset = false;
        var color: ?Serial = null;
        for (tokens[0..count]) |token| {
            if (same(token, "inset")) {
                if (inset or !allows_spread) return error.Invalid;
                inset = true;
                if (n > 0) after_lengths = true;
                continue;
            }
            if (length(token, n != 2, "")) |value| {
                if (after_lengths or n >= (if (allows_spread) @as(usize, 4) else 3)) return error.Invalid;
                try noPercent(token);
                lengths[n] = if (ctx) |context| try resolveLength(token, context, n == 2, null) else value;
                n += 1;
            } else |err| {
                if (err == error.Unsupported and std.mem.indexOfScalar(u8, token, '(') == null) return err;
                if (color != null) return error.Invalid;
                const parsed = try colorToken(token);
                if (ctx) |context| {
                    if (same(parsed.slice(), "currentcolor")) {
                        color = if (resolve_current) try one(context.current_color orelse "rgb(0, 0, 0)") else parsed;
                    } else {
                        const colors = @import("color_cssom.zig");
                        color = switch (colors.computed(token, .{ .current = context.current_color, .font_px = context.em, .scheme = context.filter_color_scheme })) {
                            .valid => |resolved| try one(resolved.slice()),
                            .unsupported => return error.Unsupported,
                            .invalid => return error.Invalid,
                        };
                    }
                } else color = parsed;
                if (n > 0) after_lengths = true;
            }
        }
        if (n < 2) return error.Invalid;
        if (ctx) |context| {
            if (color == null) color = try one(if (resolve_current) (context.current_color orelse "rgb(0, 0, 0)") else "currentcolor");
            const complete: usize = if (allows_spread) 4 else 3;
            while (n < complete) : (n += 1) lengths[n] = try one("0px");
        }
        if (out.len != 0) try out.add(", ");
        if (color) |col| {
            try out.add(col.slice());
            try out.add(" ");
        }
        for (lengths[0..n], 0..) |v, i| {
            if (i != 0) try out.add(" ");
            try out.add(v.slice());
        }
        if (inset) try out.add(" inset");
        remaining = if (comma) |i| remaining[i + 1 ..] else return out;
    }
    return error.Unsupported;
}

const css_space = " \t\r\n\x0c";
const common_keywords = "inherit initial unset revert revert-layer revert-rule";
const family_keywords = "serif sans-serif cursive fantasy monospace system-ui ui-serif ui-sans-serif ui-monospace ui-rounded math fangsong emoji";

fn decodeQuoted(text: []const u8, consumed: *usize) Fault!Serial {
    if (text.len == 0 or (text[0] != '"' and text[0] != '\'')) return error.Invalid;
    var i: usize = 1;
    var out: Serial = .{};
    while (i < text.len) {
        const byte = text[i];
        i += 1;
        if (byte == text[0]) {
            consumed.* = i;
            return out;
        }
        if (byte == 0 or std.mem.indexOfScalar(u8, "\r\n\x0c", byte) != null) return error.Invalid;
        if (byte != '\\') {
            try out.add(&.{byte});
            continue;
        }
        if (i == text.len) return error.Invalid;
        const first = i;
        while (i < text.len and i - first < 6 and std.ascii.isHex(text[i])) i += 1;
        if (i == first) {
            const escaped = text[i];
            i += 1;
            if (escaped == '\r' or escaped == '\n' or escaped == '\x0c') {
                if (escaped == '\r' and i < text.len and text[i] == '\n') i += 1;
                continue;
            }
            try out.add(&.{escaped});
        } else {
            const code = std.fmt.parseInt(u32, text[first..i], 16) catch return error.Invalid;
            if (i < text.len and std.mem.indexOfScalar(u8, css_space, text[i]) != null) {
                if (text[i] == '\r' and i + 1 < text.len and text[i + 1] == '\n') i += 1;
                i += 1;
            }
            const cp: u21 = if (code == 0 or code > 0x10ffff or (code >= 0xd800 and code <= 0xdfff)) 0xfffd else @intCast(code);
            var bytes: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(cp, &bytes) catch return error.Invalid;
            try out.add(bytes[0..n]);
        }
    }
    return error.Invalid;
}

fn emitQuoted(out: *Serial, value: []const u8) Fault!void {
    try out.add("\"");
    for (value) |c| {
        if (c < 0x20 or c == 0x7f) return error.Unsupported;
        if (c == '"' or c == '\\') try out.add("\\");
        try out.add(&.{c});
    }
    try out.add("\"");
}

fn nameWord(name: []const u8) bool {
    if (name.len == 0 or name[0] == '-' and (name.len == 1 or std.ascii.isDigit(name[1]))) return false;
    for (name, 0..) |c, i| {
        if (std.ascii.isAlphabetic(c) or c == '_' or c == '-' or c >= 0x80 or (i > 0 and std.ascii.isDigit(c))) continue;
        return false;
    }
    return true;
}
fn validFamilyWords(name: []const u8) bool {
    var it = std.mem.splitScalar(u8, name, ' ');
    while (it.next()) |part| {
        if (!nameWord(part) or word(part, family_keywords ++ " " ++ common_keywords ++ " default") != null) return false;
    }
    return true;
}

pub fn fontFamilyValue(raw: []const u8) Fault!Serial {
    var remaining = std.mem.trim(u8, raw, css_space);
    if (word(remaining, common_keywords)) |wide| return one(wide);
    var out: Serial = .{};
    for (0..16) |_| {
        if (remaining.len == 0) return error.Invalid;
        if (out.len != 0) try out.add(", ");
        if (remaining[0] == '"' or remaining[0] == '\'') {
            var consumed: usize = 0;
            const decoded = try decodeQuoted(remaining, &consumed);
            if (validFamilyWords(decoded.slice())) try out.add(decoded.slice()) else try emitQuoted(&out, decoded.slice());
            remaining = std.mem.trimStart(u8, remaining[consumed..], css_space);
            if (remaining.len == 0) return out;
            if (remaining[0] != ',') return error.Invalid;
            remaining = std.mem.trimStart(u8, remaining[1..], css_space);
        } else {
            const comma = std.mem.indexOfScalar(u8, remaining, ',');
            const item = if (comma) |i| remaining[0..i] else remaining;
            var slots: [8][]const u8 = undefined;
            const names = slots[0..try tokenList(item, &slots)];
            if (names.len == 1) if (word(names[0], family_keywords)) |generic| {
                try out.add(generic);
                remaining = if (comma) |i| std.mem.trimStart(u8, remaining[i + 1 ..], css_space) else return out;
                continue;
            };
            for (names, 0..) |name, i| {
                if (std.mem.indexOfScalar(u8, name, '\\') != null) return error.Unsupported;
                if (!validFamilyWords(name)) return error.Invalid;
                if (i > 0) try out.add(" ");
                try out.add(name);
            }
            remaining = if (comma) |i| std.mem.trimStart(u8, remaining[i + 1 ..], css_space) else return out;
        }
    }
    return error.Unsupported;
}

pub fn fontLanguageValue(raw: []const u8) Fault!Serial {
    const text = std.mem.trim(u8, raw, css_space);
    if (word(text, common_keywords ++ " normal")) |w| return one(w);
    var end: usize = 0;
    const s = try decodeQuoted(text, &end);
    const token = s.slice();
    if (end != text.len or token.len < 1 or token.len > 4) return error.Invalid;
    for (token) |ch| if (ch < 0x20 or ch > 0x7e) return error.Invalid;
    var out: Serial = .{};
    try emitQuoted(&out, std.mem.trimEnd(u8, token, " "));
    return out;
}

const FontTag = struct { tag: [4]u8, value: Serial };
fn tagLess(_: void, a: FontTag, b: FontTag) bool {
    return std.mem.order(u8, &a.tag, &b.tag) == .lt;
}
pub fn fontTags(raw: []const u8, variation: bool, context: ?LengthContext) Fault!Serial {
    var remaining = std.mem.trim(u8, raw, css_space);
    if (word(remaining, common_keywords ++ " normal")) |wide| return one(wide);
    var tags: [16]FontTag = undefined;
    var count: usize = 0;
    for (0..tags.len) |_| {
        var consumed: usize = 0;
        const decoded = try decodeQuoted(remaining, &consumed);
        if (decoded.len != 4) return error.Invalid;
        for (decoded.slice()) |c| if (c < 0x20 or c > 0x7e) return error.Invalid;
        const rest = remaining[consumed..];
        if (rest.len != 0 and std.mem.indexOfScalar(u8, css_space, rest[0]) == null and rest[0] != ',') return error.Invalid;
        const comma = shapeDelimiter(rest, ',');
        const tail = std.mem.trim(u8, if (comma) |i| rest[0..i] else rest, css_space);
        var value: Serial = .{};
        if (variation) {
            if (tail.len == 0) return error.Invalid;
            if (context) |c| {
                try value.num(try numeric(tail, c));
            } else if (try calc(tail)) |e| {
                if (e.tag != .number) return error.Invalid;
                try e.emit(&value, true);
            } else try value.num(number(tail) orelse return error.Invalid);
        } else {
            if (tail.len == 0 or same(tail, "on")) value = try one("1") else if (same(tail, "off")) {
                value = try one("0");
            } else if (context) |c| {
                // The specified grammar retains math; computed feature
                // settings are nonnegative integers using the resolved basis.
                const specified_count = try integer(tail, false);
                if (number(specified_count.slice())) |n| if (n < 0) return error.Invalid;
                const rounded = @floor((try integerMath(tail, c)) + 0.5);
                try value.num(std.math.clamp(rounded, 0, 2147483647));
            } else {
                value = try integer(tail, false);
                if (number(value.slice())) |n| if (n < 0) return error.Invalid;
            }
        }
        const pair: FontTag = .{ .tag = decoded.slice()[0..4].*, .value = value };
        if (context != null) {
            for (tags[0..count]) |*previous| {
                if (std.mem.eql(u8, &previous.tag, &pair.tag)) {
                    previous.value = value;
                    break;
                }
            } else {
                tags[count] = pair;
                count += 1;
            }
        } else {
            tags[count] = pair;
            count += 1;
        }
        if (comma) |i| {
            remaining = std.mem.trimStart(u8, rest[i + 1 ..], css_space);
        } else {
            if (context != null) std.mem.sort(FontTag, tags[0..count], {}, tagLess);
            var out: Serial = .{};
            for (tags[0..count], 0..) |v, index| {
                if (index > 0) try out.add(", ");
                try emitQuoted(&out, &v.tag);
                if (variation or !same(v.value.slice(), "1")) {
                    try out.add(" ");
                    try out.add(v.value.slice());
                }
            }
            return out;
        }
    }
    return error.Unsupported;
}

const TransformAngle = struct { scalar: f64, unit: []const u8 };
fn cssAngle(raw: []const u8) ?TransformAngle {
    const t = std.mem.trim(u8, raw, " \r\n\t");
    var i = t.len;
    while (i > 0 and std.ascii.isAlphabetic(t[i - 1])) i -= 1;
    const kind = word(t[i..], "deg rad grad turn") orelse return null;
    return .{ .scalar = number(t[0..i]) orelse return null, .unit = kind };
}

fn rotateValue(tokens: []const []const u8, context: ?LengthContext) Fault!Serial {
    const computed_angle = context != null;
    if (tokens.len == 1 and same(tokens[0], "none")) return one("none");
    if (tokens.len == 1 and (trackFunction(tokens[0], "calc") != null or MathOp.starts(tokens[0]) != null))
        return cssAngleExpression(tokens[0], context);
    if (tokens.len != 1 and tokens.len != 2 and tokens.len != 4) return error.Invalid;
    var angle: ?TransformAngle = null;
    var keyword_axis: ?[]const u8 = null;
    var vector: [3]f64 = undefined;
    var count: usize = 0;
    for (tokens) |token| {
        if (cssAngle(token)) |a| {
            if (angle != null) return error.Invalid;
            angle = a;
        } else if (word(token, "x y z")) |a| {
            if (keyword_axis != null) return error.Invalid;
            keyword_axis = a;
        } else {
            if (count == vector.len) return error.Invalid;
            vector[count] = number(token) orelse return if (deferred(token)) error.Unsupported else error.Invalid;
            count += 1;
        }
    }
    var a = angle orelse return error.Invalid;
    if (count != 0 and (count != 3 or keyword_axis != null)) return error.Invalid;
    var out: Serial = .{};
    if (count == 3) {
        var aligned: ?usize = null;
        for (vector, 0..) |coord, i| {
            if (coord != 0) {
                if (aligned != null) {
                    aligned = null;
                    break;
                }
                aligned = i;
            }
        }
        if (aligned) |axis| {
            keyword_axis = switch (axis) {
                0 => "x",
                1 => "y",
                else => "z",
            };
            if (vector[axis] < 0) a.scalar = -a.scalar;
        } else {
            for (vector) |coord| {
                try out.num(coord);
                try out.add(" ");
            }
        }
    }
    if (keyword_axis) |axis| if (!same(axis, "z")) {
        try out.add(axis);
        try out.add(" ");
    };
    if (computed_angle) {
        a.scalar *= if (same(a.unit, "grad")) @as(f64, 0.9) else if (same(a.unit, "turn")) 360 else if (same(a.unit, "rad")) 180.0 / std.math.pi else 1;
        a.unit = "deg";
    }
    try out.num(a.scalar);
    try out.add(a.unit);
    return out;
}

const ScaleCalculation = struct { expression: Expr, percent: bool };

fn scaleCalculation(raw: []const u8) Fault!?ScaleCalculation {
    const e = (try calc(raw)) orelse return null;
    var percent = e.tag == .length_percent and
        (e.used_units & ~(@as(u64, 1) << @backingInt(Unit.percent))) == 0 and
        (e.had_percent or e.symbol_count != 0);
    for (e.symbols[0..e.symbol_count]) |part| if (part.unit != .percent) {
        percent = false;
    };
    if (e.tag != .number and !percent) return error.Invalid;
    return .{ .expression = e, .percent = percent };
}

fn literalScaleRatio(raw: []const u8) Fault!f64 {
    const percent = std.mem.endsWith(u8, raw, "%");
    const n = number(if (percent) raw[0 .. raw.len - 1] else raw) orelse
        return if (deferred(raw)) error.Unsupported else error.Invalid;
    return if (percent) n / 100 else n;
}

fn resolveScaleCalculation(parsed: ScaleCalculation, ctx: LengthContext) Fault!f64 {
    return if (parsed.percent)
        (try resolveExpr(parsed.expression, ctx, 1, 0)).px
    else
        try resolveNumber(parsed.expression, ctx, null, 0);
}

pub const ScaleFactors = union(enum) { none, ratios: [3]f64 };

/// Typed counterpart to computedTransform(scale). Never reparse rounded
/// CSSOM serialization for geometry, nor conflate an explicit 1 with none.
/// The cascade supplies substituted values and real layout-dependent inputs.
pub fn computedScaleFactors(raw: []const u8, ctx: LengthContext) Fault!ScaleFactors {
    const closed = try finishTransformMath(raw);
    var storage: [8][]const u8 = undefined;
    const tokens = storage[0..try tokenList(closed.slice(), &storage)];
    if (tokens.len == 1 and same(tokens[0], "none")) return .none;
    if (tokens.len == 0 or tokens.len > 3) return error.Invalid;
    var result: [3]f64 = @splat(1);
    for (tokens, 0..) |token, i| {
        result[i] = if (try scaleCalculation(token)) |recipe|
            try resolveScaleCalculation(recipe, ctx)
        else
            try literalScaleRatio(token);
    }
    for (result) |n| if (!std.math.isFinite(n)) return error.Unsupported;
    if (tokens.len == 1) result[1] = result[0];
    return .{ .ratios = result };
}

fn scaleValue(tokens: []const []const u8, context: ?LengthContext) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "none")) return one("none");
    if (tokens.len > 3) return error.Invalid;
    var values: [3]Serial = undefined;
    for (tokens, 0..) |tok, i| {
        var component: Serial = .{};
        if (try scaleCalculation(tok)) |recipe| {
            if (context) |ctx| {
                const n = try resolveScaleCalculation(recipe, ctx);
                if (recipe.expression.nonlinear or !std.math.isFinite(n))
                    try propertyFloat(&component, if (std.math.isNan(n)) 0 else std.math.clamp(n, -std.math.floatMax(f64), std.math.floatMax(f64)))
                else
                    try component.num(n);
            } else try recipe.expression.emit(&component, true);
        } else {
            const n = try literalScaleRatio(tok);
            if (@abs(n) > 1e18) try propertyFloat(&component, n) else try component.num(n);
        }
        values[i] = component;
    }
    var n = tokens.len;
    if (n == 3 and same(values[2].slice(), "1")) n = 2;
    if (n == 2 and sameSerial(values[0], values[1])) n = 1;
    var out: Serial = .{};
    for (values[0..n], 0..) |v, i| {
        if (i > 0) try out.add(" ");
        try out.add(v.slice());
    }
    return out;
}

// CSS Syntax consumes a function to the end of input if no closing
// delimiter is supplied. Restrict this bounded normalization to unquoted
// transform math; do not recover bad closers, strings, or malformed comments.
fn finishTransformMath(raw: []const u8) Fault!Serial {
    var result = try one(raw);
    var depth: usize = 0;
    for (raw) |byte| switch (byte) {
        '(' => {
            if (depth == 8) return error.Unsupported;
            depth += 1;
        },
        ')' => {
            if (depth == 0) return error.Invalid;
            depth -= 1;
        },
        '"', '\'', '\\' => return error.Unsupported,
        else => {},
    };
    for (0..depth) |_| try result.add(")");
    return result;
}

const TransformOp = enum {
    matrix,
    matrix3d,
    translate,
    translatex,
    translatey,
    translatez,
    translate3d,
    scale,
    scalex,
    scaley,
    scalez,
    scale3d,
    rotate,
    rotatex,
    rotatey,
    rotatez,
    rotate3d,
    skew,
    skewx,
    skewy,
    perspective,

    fn arity(op: TransformOp) struct { usize, usize } {
        return switch (op) {
            .matrix => .{ 6, 6 },
            .matrix3d => .{ 16, 16 },
            .translate3d, .scale3d => .{ 3, 3 },
            .rotate3d => .{ 4, 4 },
            .translate, .scale, .skew => .{ 1, 2 },
            else => .{ 1, 1 },
        };
    }

    fn cssName(op: TransformOp) []const u8 {
        // Pinned Chromium uses canonical capital axis spellings in CSSOM.
        return switch (op) {
            .translatex => "translateX",
            .translatey => "translateY",
            .translatez => "translateZ",
            .scalex => "scaleX",
            .scaley => "scaleY",
            .scalez => "scaleZ",
            .rotatex => "rotateX",
            .rotatey => "rotateY",
            .rotatez => "rotateZ",
            .skewx => "skewX",
            .skewy => "skewY",
            else => @tagName(op),
        };
    }
};

pub fn isTransformList(name: []const u8) bool {
    return same(name, "transform") or same(name, "-webkit-transform");
}

pub fn perspectiveValue(raw: []const u8, ctx: ?LengthContext, prefixed: bool) Fault!Serial {
    if (word(raw, "none")) |v| return one(v);
    if (prefixed) {
        const plain = number(raw);
        const calculated: ?f64 = if (plain == null) e: {
            if (try calc(raw)) |expr| {
                if (expr.tag == .number) {
                    if (ctx == null and expr.symbol_count != 0) return error.Unsupported;
                    break :e try resolveNumber(expr, ctx orelse .{}, null, 0);
                }
            }
            break :e null;
        } else null;
        if (plain orelse calculated) |n| {
            if (plain != null and n < 0) return error.Invalid;
            var out: Serial = .{};
            try out.num(@max(0, n));
            try out.add("px");
            return out;
        }
    }
    return filterLength(raw, ctx, true);
}

fn factorComponent(raw: []const u8, ctx: ?LengthContext, allow_percent: bool) Fault!Serial {
    var out: Serial = .{};
    if (try calc(raw)) |e| {
        const percent = allow_percent and e.tag == .length_percent and e.had_percent and (e.used_units & ~(@as(u64, 1) << @backingInt(Unit.percent))) == 0;
        if (e.tag != .number and !percent) return error.Invalid;
        if (percent) for (e.symbols[0..e.symbol_count]) |term| {
            if (term.unit != .percent) return error.Invalid;
        };
        if (ctx) |c| {
            const n = if (percent) (try resolveExpr(e, c, 1, 0)).px else try resolveNumber(e, c, null, 0);
            if (std.math.isInf(n)) return error.Unsupported;
            if (e.nonlinear or std.math.isNan(n)) try propertyFloat(&out, if (std.math.isNan(n)) 0 else n) else try out.num(n);
        } else try e.emit(&out, true);
        return out;
    }
    const percent = allow_percent and std.mem.endsWith(u8, raw, "%");
    const n = number(if (percent) raw[0 .. raw.len - 1] else raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    try out.num(if (percent) n / 100 else n);
    return out;
}

fn transformComponent(op: TransformOp, index: usize, raw: []const u8, ctx: ?LengthContext, prefixed: bool) Fault!Serial {
    return switch (op) {
        .matrix, .matrix3d => factorComponent(raw, ctx, false),
        .scale, .scalex, .scaley, .scalez, .scale3d => factorComponent(raw, ctx, true),
        .rotate, .rotatex, .rotatey, .rotatez, .rotate3d, .skew, .skewx, .skewy => if (op == .rotate3d and index < 3)
            factorComponent(raw, ctx, false)
        else if (number(raw) == 0)
            one("0deg")
        else
            cssAngleExpression(raw, ctx),
        .translate, .translatex, .translatey, .translatez, .translate3d => {
            if (op == .translatez or (op == .translate3d and index == 2)) return filterLength(raw, ctx, false);
            const axis_y = op == .translatey or (op != .translatex and index == 1);
            return if (ctx) |c| resolveLength(raw, c, false, if (axis_y) c.transform_height else c.transform_width) else length(raw, true, "");
        },
        .perspective => perspectiveValue(raw, ctx, prefixed),
    };
}

const Matrix = [16]f64;
const identity_matrix: Matrix = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
fn matrixProduct(a: Matrix, b: Matrix) Fault!Matrix {
    var m: Matrix = @splat(0);
    for (0..4) |column| for (0..4) |row| {
        for (0..4) |k| m[column * 4 + row] += a[k * 4 + row] * b[column * 4 + k];
        if (!std.math.isFinite(m[column * 4 + row])) return error.Unsupported;
    };
    return m;
}
fn angleRadians(deg: f64) f64 {
    return deg * (std.math.pi / 180.0);
}
fn cardinalSinCos(deg: f64) struct { f64, f64 } {
    const a = @mod(deg, 360);
    if (a == 0) return .{ 0, 1 };
    if (a == 90) return .{ 1, 0 };
    if (a == 180) return .{ 0, -1 };
    if (a == 270) return .{ -1, 0 };
    return .{ @sin(angleRadians(a)), @cos(angleRadians(a)) };
}
fn componentMatrix(op: TransformOp, n: []const f64) Fault!Matrix {
    var m = identity_matrix;
    switch (op) {
        .matrix => for ([_]usize{ 0, 1, 4, 5, 12, 13 }, n) |i, value| {
            m[i] = value;
        },
        .matrix3d => m = n[0..16].*,
        .translate, .translate3d => {
            m[12] = n[0];
            if (n.len >= 2) m[13] = n[1];
            if (n.len >= 3) m[14] = n[2];
        },
        .translatex, .translatey, .translatez => m[if (op == .translatex) 12 else if (op == .translatey) 13 else 14] = n[0],
        .scale, .scale3d => {
            m[0] = n[0];
            m[5] = if (n.len >= 2) n[1] else n[0];
            if (n.len >= 3) m[10] = n[2];
        },
        .scalex, .scaley, .scalez => m[if (op == .scalex) 0 else if (op == .scaley) 5 else 10] = n[0],
        .rotate, .rotatex, .rotatey, .rotatez, .rotate3d => {
            const axis: [3]f64 = if (op == .rotate3d) n[0..3].* else if (op == .rotatex) .{ 1, 0, 0 } else if (op == .rotatey) .{ 0, 1, 0 } else .{ 0, 0, 1 };
            const magnitude = @max(@abs(axis[0]), @abs(axis[1]), @abs(axis[2]));
            if (magnitude == 0) return m;
            const u = axis[0] / magnitude;
            const v = axis[1] / magnitude;
            const w = axis[2] / magnitude;
            const norm = @sqrt(u * u + v * v + w * w);
            const x = u / norm;
            const y = v / norm;
            const z = w / norm;
            const sin, const cos = cardinalSinCos(n[n.len - 1]);
            const t = 1 - cos;
            m = .{ t * x * x + cos, t * x * y + sin * z, t * x * z - sin * y, 0, t * x * y - sin * z, t * y * y + cos, t * y * z + sin * x, 0, t * x * z + sin * y, t * y * z - sin * x, t * z * z + cos, 0, 0, 0, 0, 1 };
        },
        .skew, .skewx, .skewy => {
            if (op != .skewy) m[4] = @sin(angleRadians(n[0])) / @cos(angleRadians(n[0]));
            if (op == .skewy or n.len == 2) m[1] = @sin(angleRadians(n[n.len - 1])) / @cos(angleRadians(n[n.len - 1]));
        },
        .perspective => if (n.len != 0) {
            m[11] = -1 / @max(n[0], 1);
        },
    }
    return m;
}

// Chromium's resolved matrix serializer emits six significant digits,
// switching to scientific notation outside the fixed-format range.
fn matrixNumber(out: *Serial, n: f64) Fault!void {
    if (@abs(n) > 1e18) return error.Unsupported;
    try propertyFloat(out, n);
}
fn propertyFloat(out: *Serial, n: f64) Fault!void {
    const absolute = @abs(n);
    if (absolute == 0) return out.add("0");
    if (!std.math.isFinite(n)) return error.Unsupported;
    var magnitude = absolute;
    var exponent: i16 = 0;
    while (magnitude < 1) {
        magnitude *= 10;
        exponent -= 1;
    }
    while (magnitude >= 10) {
        magnitude /= 10;
        exponent += 1;
    }
    var mantissa: u32 = @intFromFloat(@round(magnitude * 100000));
    if (mantissa == 1000000) {
        mantissa = 100000;
        exponent += 1;
    }
    if (n < 0) try out.add("-");
    if (exponent >= -4 and exponent < 6) {
        var base: f64 = 1;
        for (0..@as(usize, @intCast(5 - exponent))) |_| base *= 10;
        return out.num(@as(f64, @floatFromInt(mantissa)) / base);
    }
    try out.num(@as(f64, @floatFromInt(mantissa)) / 100000);
    try out.add(if (exponent < 0) "e-" else "e+");
    var digits: [5]u8 = undefined;
    const exp = std.fmt.bufPrint(&digits, "{d}", .{@abs(exponent)}) catch return error.Unsupported;
    if (exp.len == 1) try out.add("0");
    try out.add(exp);
}
fn matrixSerial(m: Matrix) Fault!Serial {
    const is_2d = m[2] == 0 and m[3] == 0 and m[6] == 0 and m[7] == 0 and m[8] == 0 and m[9] == 0 and m[10] == 1 and m[11] == 0 and m[14] == 0 and m[15] == 1;
    var out = try one(if (is_2d) "matrix(" else "matrix3d(");
    const order: []const usize = if (is_2d) &.{ 0, 1, 4, 5, 12, 13 } else &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
    for (order, 0..) |index, i| {
        if (i != 0) try out.add(", ");
        try matrixNumber(&out, m[index]);
    }
    try out.add(")");
    return out;
}

pub fn transformList(raw: []const u8, ctx: ?LengthContext, prefixed: bool) Fault!Serial {
    if (raw.len > max_input) return error.Unsupported;
    if (word(std.mem.trim(u8, raw, css_space), "none")) |v| return one(v);
    var out: Serial = .{};
    var m = identity_matrix;
    var remaining = raw;
    var terms: u8 = 0;
    while (try valueFunctionToken(&remaining)) |piece| {
        terms += 1;
        if (terms > 32) return error.Unsupported;
        const open = std.mem.indexOfScalar(u8, piece, '(') orelse unreachable;
        const op = inline for (@typeInfo(TransformOp).@"enum".field_names) |field| {
            if (same(piece[0..open], field)) break @field(TransformOp, field);
        } else return error.Invalid;
        var args: CssList = .{ .rest = piece[open + 1 .. piece.len - 1] };
        const min, const max = op.arity();
        if (ctx == null) {
            if (terms != 1) try out.add(" ");
            try out.add(op.cssName());
            try out.add("(");
        }
        var n: [16]f64 = undefined;
        var count: usize = 0;
        var identity_perspective = false;
        while (try args.next()) |arg| {
            if (count == max) return error.Invalid;
            const component = try transformComponent(op, count, arg, ctx, prefixed);
            const v = component.slice();
            if (ctx != null) {
                identity_perspective = op == .perspective and same(v, "none");
                const num = if (std.mem.endsWith(u8, v, "px")) v[0 .. v.len - 2] else if (std.mem.endsWith(u8, v, "deg")) v[0 .. v.len - 3] else v;
                n[count] = if (identity_perspective) 0 else number(num) orelse return error.Unsupported;
            } else {
                if (count > 0) try out.add(", ");
                try out.add(v);
            }
            count += 1;
        }
        if (count < min) return error.Invalid;
        if (ctx != null) m = try matrixProduct(m, try componentMatrix(op, n[0..if (identity_perspective) 0 else count])) else try out.add(")");
    }
    if (terms == 0) return error.Invalid;
    return if (ctx != null) matrixSerial(m) else out;
}

pub fn computedTransform(name: []const u8, raw: []const u8, ctx: LengthContext) Fault!Serial {
    const closed = try finishTransformMath(raw);
    var slots: [8][]const u8 = undefined;
    const tokens = slots[0..try tokenList(closed.slice(), &slots)];
    if (same(name, "rotate")) return rotateValue(tokens, ctx);
    if (same(name, "scale")) return scaleValue(tokens, ctx);
    if (same(name, "translate")) return aestheticTranslate(tokens, ctx);
    return error.Unsupported;
}

const Axis = enum { x, y, ambiguous };
fn axisOf(tok: []const u8) ?Axis {
    if (word(tok, "left right")) |_| return .x;
    if (word(tok, "top bottom")) |_| return .y;
    if (same(tok, "center")) return .ambiguous;
    return null;
}
fn axisName(tok: []const u8) []const u8 {
    return word(tok, "left right top bottom center") orelse tok;
}
fn positionTerm(tok: []const u8) Fault!Serial {
    return if (axisOf(tok) != null) one(axisName(tok)) else length(tok, true, "");
}
fn joinPosition(out: *Serial, t: Serial) Fault!void {
    if (out.len != 0) try out.add(" ");
    try out.add(t.slice());
}

fn position2(tokens: []const []const u8) Fault![2]Serial {
    if (tokens.len == 1) {
        const a = try positionTerm(tokens[0]);
        const middle = try one("center");
        return if (axisOf(tokens[0]) == .y) .{ middle, a } else .{ a, middle };
    }
    if (tokens.len != 2) return error.Invalid;
    const a = axisOf(tokens[0]);
    const b = axisOf(tokens[1]);
    if (a != null and b != null) {
        if ((a == .x and b == .x) or (a == .y and b == .y)) return error.Invalid;
        if (a == .y or b == .x) return .{ try positionTerm(tokens[1]), try positionTerm(tokens[0]) };
        return .{ try positionTerm(tokens[0]), try positionTerm(tokens[1]) };
    }
    if (a == .y or b == .x) return error.Invalid;
    return .{ try positionTerm(tokens[0]), try positionTerm(tokens[1]) };
}

fn positionOffsetPair(tokens: []const []const u8, allow_short: bool) Fault![2]Serial {
    if (tokens.len != 4 and !(allow_short and tokens.len == 3)) return error.Invalid;
    var x: ?Serial = null;
    var y: ?Serial = null;
    var center = false;
    var i: usize = 0;
    while (i < tokens.len) {
        const term = tokens[i];
        const axis = axisOf(term) orelse return error.Invalid;
        i += 1;
        if (axis == .ambiguous) {
            if (center or !allow_short) return error.Invalid;
            center = true;
            continue;
        }
        var value = try one(axisName(term));
        if (i < tokens.len and axisOf(tokens[i]) == null) {
            try joinPosition(&value, try length(tokens[i], true, ""));
            i += 1;
        } else if (!allow_short) return error.Invalid;
        const slot = if (axis == .x) &x else &y;
        if (slot.* != null) return error.Invalid;
        slot.* = value;
    }
    if (center) {
        if ((x == null) == (y == null)) return error.Invalid;
        if (x == null) x = try one("center") else y = try one("center");
    }
    return .{ x orelse return error.Invalid, y orelse return error.Invalid };
}

fn positionOffsets(tokens: []const []const u8, allow_short: bool) Fault!Serial {
    const xy = try positionOffsetPair(tokens, allow_short);
    var out = xy[0];
    try joinPosition(&out, xy[1]);
    return out;
}

/// Parse paired declared background positions before serializing independent
/// axis lists. Keeping pairs avoids ambiguity between edge-offset and x/y values.
pub fn splitBackgroundPosition(raw: []const u8) Fault![2]Serial {
    var remaining = std.mem.trim(u8, raw, css_space);
    var result = [2]Serial{ .{}, .{} };
    for (0..16) |_| {
        const end = shapeDelimiter(remaining, ',');
        var slots: [8][]const u8 = undefined;
        const terms = slots[0..try tokenList(remaining[0 .. end orelse remaining.len], &slots)];
        const xy = if (terms.len <= 2) try position2(terms) else try positionOffsetPair(terms, true);
        for (&result, xy) |*axis, value| {
            if (axis.len != 0) try axis.add(", ");
            try axis.add(value.slice());
        }
        remaining = if (end) |i| remaining[i + 1 ..] else return result;
    }
    return error.Unsupported;
}

/// Join corresponding layers only; unmatched axes are valid declarations but
/// do not serialize as this shorthand. Size/repeat matching belongs to paint.
pub fn joinBackgroundPosition(x: []const u8, y: []const u8) Fault!?Serial {
    var xa = CssList{ .rest = x };
    var ya = CssList{ .rest = y };
    var out: Serial = .{};
    while (try xa.next()) |xs| {
        const ys = (try ya.next()) orelse return null;
        if (out.len != 0) try out.add(", ");
        try out.add(xs);
        try out.add(" ");
        try out.add(ys);
    }
    if (try ya.next() != null) return null;
    return out;
}

/// Preserve a partial layer in the declared shorthand serialization
/// when independently written axis lists differ in cardinality.
pub fn serializeBackgroundPosition(x: []const u8, y: []const u8) Fault!Serial {
    var xa = CssList{ .rest = x };
    var ya = CssList{ .rest = y };
    var out: Serial = .{};
    while (true) {
        const xs = try xa.next();
        const ys = try ya.next();
        if (xs == null and ys == null) break;
        if (out.len != 0) try out.add(", ");
        if (xs) |v| try out.add(v);
        if (ys) |v| {
            if (xs != null) try out.add(" ");
            try out.add(v);
        }
    }
    return out;
}

/// CSSOM image roster validation is separate from fetch/paint. Each item
/// still uses the existing typed image parser; this admits no URL access.
pub fn specifiedBackgroundImages(raw: []const u8) Fault!Serial {
    var list: CssList = .{ .rest = raw, .string_terms = true };
    var out: Serial = .{};
    var count: usize = 0;
    while (try list.next()) |item| : (count += 1) {
        if (count == 16) return error.Unsupported;
        const parsed = switch (specified("background-image", item)) {
            .valid => |v| v,
            .invalid => return error.Invalid,
            .unsupported => return error.Unsupported,
        };
        if (count != 0 and word(parsed.slice(), common_keywords) != null) return error.Invalid;
        if (count != 0) try out.add(", ");
        try out.add(parsed.slice());
    }
    if (count > 1) {
        var first: CssList = .{ .rest = out.slice(), .string_terms = true };
        if (word((try first.next()).?, common_keywords) != null) return error.Invalid;
    }
    return out;
}

pub fn backgroundImageLayerCount(serialized: []const u8) Fault!usize {
    var list: CssList = .{ .rest = serialized, .string_terms = true };
    var count: usize = 0;
    while (try list.next() != null) : (count += 1) if (count == 16) return error.Unsupported;
    return count;
}

pub fn computeBackgroundAxes(x: []const u8, y: []const u8, image_count: usize, context: LengthContext) Fault!Serial {
    if (image_count == 0 or image_count > 16) return error.Unsupported;
    var items: [2][16][]const u8 = undefined;
    var count = [2]usize{ 0, 0 };
    for ([_][]const u8{ x, y }, &items, &count) |list, *axis, *axis_count| {
        var layers: CssList = .{ .rest = list };
        while (try layers.next()) |part| {
            if (axis_count.* == axis.len) return error.Unsupported;
            axis[axis_count.*] = part;
            axis_count.* += 1;
        }
        if (axis_count.* == 0) return error.Invalid;
    }
    var out: Serial = .{};
    for (0..image_count) |i| {
        if (i != 0) try out.add(", ");
        for (items, count, 0..) |axis, axis_count, k| {
            var slots: [8][]const u8 = undefined;
            const terms = slots[0..try tokenList(axis[i % axis_count], &slots)];
            // Edge offset repetition changes Chromium's computed
            // serialization provenance. Do not guess it in this adapter.
            if (i >= axis_count and terms.len == 2 and word(terms[0], "right bottom") != null) return error.Unsupported;
            const used = if (terms.len == 1) try computedPositionTerm(terms[0], context) else if (terms.len == 2) try computedEdge(terms[0], terms[1], context) else return error.Invalid;
            if (k != 0) try out.add(" ");
            try out.add(used.slice());
        }
    }
    return out;
}

fn graphicPosition(name: []const u8, raw: []const u8) Fault!Serial {
    var remaining = std.mem.trim(u8, raw, css_space);
    if (word(remaining, common_keywords)) |wide| return one(wide);
    if (same(name, "offset-anchor") or same(name, "offset-position"))
        if (word(remaining, if (same(name, "offset-anchor")) "auto" else "auto normal")) |key| return one(key);
    const layer = word(name, "background-position background-position-x background-position-y mask-position") != null;
    var result: Serial = .{};
    for (0..16) |_| {
        const comma = if (layer) shapeDelimiter(remaining, ',') else null;
        const item = if (comma) |i| remaining[0..i] else remaining;
        var slots: [8][]const u8 = undefined;
        const tokens = slots[0..try tokenList(item, &slots)];
        var out: Serial = .{};
        if (word(name, "background-position-x background-position-y") != null) {
            if (tokens.len > 2) return error.Invalid;
            const axes = if (same(name, "background-position-x")) "left right x-start x-end" else "top bottom y-start y-end";
            if (word(tokens[0], axes)) |start| {
                out = try one(start);
                if (tokens.len == 2) try joinPosition(&out, try length(tokens[1], true, ""));
            } else if (tokens.len == 1) {
                out = if (same(tokens[0], "center")) try one("center") else try length(tokens[0], true, "");
            } else return error.Invalid;
        } else if (same(name, "transform-origin")) {
            if (tokens.len > 3) return error.Invalid;
            const xy = try position2(tokens[0..@min(tokens.len, 2)]);
            out = xy[0];
            try joinPosition(&out, xy[1]);
            if (tokens.len == 3) {
                try noPercent(tokens[2]);
                const z = try length(tokens[2], true, "");
                if (!same(z.slice(), "0px")) try joinPosition(&out, z);
            }
        } else if (tokens.len <= 2) {
            const xy = try position2(tokens);
            out = xy[0];
            try joinPosition(&out, xy[1]);
        } else {
            out = try positionOffsets(tokens, same(name, "background-position"));
        }
        if (result.len > 0) try result.add(", ");
        try result.add(out.slice());
        remaining = if (comma) |i| remaining[i + 1 ..] else return result;
    }
    return error.Unsupported;
}

fn computedPositionTerm(value: []const u8, c: LengthContext) Fault!Serial {
    if (word(value, "center left top right bottom")) |w| {
        return one(if (same(w, "center")) "50%" else if (same(w, "left") or same(w, "top")) "0%" else "100%");
    }
    return resolveLength(value, c, false, null);
}

fn computedEdge(side: []const u8, offset: []const u8, c: LengthContext) Fault!Serial {
    if (word(side, "left top") != null) return resolveLength(offset, c, false, null);
    if (word(side, "right bottom") == null) return error.Invalid;
    var expression = try one("calc(100% - ");
    try expression.add(offset);
    try expression.add(")");
    return resolveLength(expression.slice(), c, false, null);
}

pub fn computedObjectPosition(raw: []const u8, c: LengthContext) Fault!Serial {
    const grammar = try graphicPosition("object-position", raw);
    var slots: [8][]const u8 = undefined;
    const tokens = slots[0..try tokenList(grammar.slice(), &slots)];
    var x: Serial = undefined;
    var y: Serial = undefined;
    if (tokens.len == 2) {
        x = try computedPositionTerm(tokens[0], c);
        y = try computedPositionTerm(tokens[1], c);
    } else if (tokens.len == 4) {
        x = try computedEdge(tokens[0], tokens[1], c);
        y = try computedEdge(tokens[2], tokens[3], c);
    } else return error.Unsupported;
    try joinPosition(&x, y);
    return x;
}

pub fn isTransformOrigin(name: []const u8) bool {
    return same(name, "transform-origin") or same(name, "perspective-origin");
}
fn originTerm(raw: []const u8, ctx: LengthContext, extent: ?f64) Fault!Serial {
    if (axisOf(raw) != null) {
        const fraction: f64 = if (same(raw, "center")) 0.5 else if (word(raw, "left top") != null) 0 else 1;
        var out: Serial = .{};
        try out.num(fraction * (extent orelse return error.Unsupported));
        try out.add("px");
        return out;
    }
    const v = try resolveLength(raw, ctx, false, extent);
    if (!std.mem.endsWith(u8, v.slice(), "px")) return error.Unsupported;
    return v;
}
fn originEdge(side: []const u8, offset: []const u8, ctx: LengthContext, extent: ?f64) Fault!Serial {
    if (word(side, "left top") != null) return originTerm(offset, ctx, extent);
    if (word(side, "right bottom") == null) return error.Invalid;
    const resolved = try originTerm(offset, ctx, extent);
    const px = number(resolved.slice()[0 .. resolved.len - 2]) orelse return error.Unsupported;
    var out: Serial = .{};
    try out.num((extent orelse return error.Unsupported) - px);
    try out.add("px");
    return out;
}
fn serializedOriginLength(length_value: Serial, fixed_point: bool) Fault!Serial {
    const v = length_value.slice();
    if (v.len <= 2 or !std.mem.endsWith(u8, v, "px")) return error.Unsupported;
    const px = number(v[0 .. v.len - 2]) orelse return error.Unsupported;
    var out: Serial = .{};
    // Blink's perspective origin resolves through a LayoutUnit, truncating
    // to a signed 1/64 CSS px. Transform origin retains its float coordinate.
    try matrixNumber(&out, if (fixed_point) @trunc(px * 64) / 64 else px);
    try out.add("px");
    return out;
}
pub fn computedOrigin(name: []const u8, raw: []const u8, ctx: LengthContext) Fault!Serial {
    const grammar = try graphicPosition(name, raw);
    var slots: [8][]const u8 = undefined;
    const tokens = slots[0..try tokenList(grammar.slice(), &slots)];
    const fixed_point = same(name, "perspective-origin");
    if (tokens.len == 4) {
        var out = try serializedOriginLength(try originEdge(tokens[0], tokens[1], ctx, ctx.transform_width), fixed_point);
        try joinPosition(&out, try serializedOriginLength(try originEdge(tokens[2], tokens[3], ctx, ctx.transform_height), fixed_point));
        return out;
    }
    if (tokens.len != 2 and tokens.len != 3) return error.Invalid;
    var out = try serializedOriginLength(try originTerm(tokens[0], ctx, ctx.transform_width), fixed_point);
    try joinPosition(&out, try serializedOriginLength(try originTerm(tokens[1], ctx, ctx.transform_height), fixed_point));
    if (tokens.len == 3) {
        const z = try filterLength(tokens[2], ctx, false);
        if (!same(z.slice(), "0px")) try joinPosition(&out, try serializedOriginLength(z, fixed_point));
    }
    return out;
}

fn valueTokens(raw: []const u8, buffer: [][]const u8) Fault![]const []const u8 {
    var iter: Tokens = .{ .raw = raw };
    var count: usize = 0;
    while (iter.next() catch return error.Unsupported) |piece| {
        if (std.ascii.startsWithIgnoreCase(piece, "var(") or std.ascii.startsWithIgnoreCase(piece, "env(") or
            std.mem.indexOfScalar(u8, piece, '\\') != null) return error.Unsupported;
        if (count == buffer.len) return error.Invalid;
        buffer[count] = piece;
        count += 1;
    }
    if (count == 0) return error.Invalid;
    return buffer[0..count];
}

fn emitSides(list: []const Serial, axis: bool) Fault!Serial {
    const n = list.len;
    std.debug.assert(n > 0 and n <= 4);
    var stop = n;
    if (axis and n == 4 and sameSerial(list[1], list[3])) stop = 3;
    if (axis and stop == 3 and sameSerial(list[0], list[2])) stop = 2;
    if (stop == 2 and sameSerial(list[0], list[1])) stop = 1;
    var out: Serial = .{};
    for (list[0..stop], 0..) |v, i| {
        if (i != 0) try out.add(" ");
        try out.add(v.slice());
    }
    return out;
}

fn nonnegativeNumber(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (try calc(raw)) |expr| {
        if (expr.tag != .number) return error.Invalid;
        if (ctx) |c| {
            var out: Serial = .{};
            try out.num(@max(0, try numeric(raw, c)));
            return out;
        }
        var out: Serial = .{};
        try expr.emit(&out, true);
        return out;
    }
    const v = number(raw) orelse return error.Invalid;
    if (v < 0) return error.Invalid;
    var out: Serial = .{};
    try out.num(v);
    return out;
}

fn imageComponent(raw: []const u8, property: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (same(property, "border-image-slice")) {
        if (std.mem.endsWith(u8, raw, "%")) return length(raw, false, "");
        if (try calc(raw)) |expr| {
            if (expr.tag == .length_percent) {
                for (units, 0..) |_, i| {
                    if (expr.used_units & (@as(u64, 1) << @intCast(i)) != 0 and i != @backingInt(Unit.percent))
                        return error.Invalid;
                }
                return if (ctx) |c| resolveLength(raw, c, true, null) else length(raw, false, "");
            }
        }
        return nonnegativeNumber(raw, ctx);
    }
    if (same(property, "border-image-width") and same(raw, "auto")) return one("auto");
    if (number(raw) != null) return nonnegativeNumber(raw, ctx);
    if (try calc(raw)) |expr| {
        if (expr.tag == .number) return nonnegativeNumber(raw, ctx);
    }
    if (same(property, "border-image-outset")) return noPercentLength(raw, ctx, "");
    return if (ctx) |c| resolveLength(raw, c, true, null) else length(raw, false, "");
}

fn borderImageTokens(property: []const u8, tokens: []const []const u8, ctx: ?LengthContext) Fault!Serial {
    if (same(property, "border-image-repeat")) {
        if (tokens.len > 2) return error.Invalid;
        var values: [2]Serial = undefined;
        for (tokens, 0..) |token, i| values[i] = try one(word(token, "stretch repeat round space") orelse return error.Invalid);
        return emitSides(values[0..tokens.len], false);
    }
    const is_slice = same(property, "border-image-slice");
    const has_fill = is_slice and (same(tokens[0], "fill") or same(tokens[tokens.len - 1], "fill"));
    const start: usize = @intFromBool(has_fill and same(tokens[0], "fill"));
    const end = tokens.len - @intFromBool(has_fill and start == 0);
    const components = tokens[start..end];
    if (components.len == 0 or components.len > 4) return error.Invalid;
    var values: [4]Serial = undefined;
    for (components, 0..) |part, i| values[i] = try imageComponent(part, property, ctx);
    var out = try emitSides(values[0..components.len], true);
    if (has_fill) try out.add(" fill");
    return out;
}

fn colorScheme(raw: []const u8) Fault!Serial {
    const Schemes = @import("color_scheme.zig");
    var iter: Tokens = .{ .raw = raw };
    const first = (iter.next() catch return error.Unsupported) orelse return error.Invalid;
    if (std.ascii.startsWithIgnoreCase(first, "var(") or std.ascii.startsWithIgnoreCase(first, "env("))
        return error.Unsupported;
    if (word(first, common_keywords)) |wide| {
        if ((iter.next() catch return error.Unsupported) == null) return one(wide);
        return error.Invalid;
    }
    const scheme = Schemes.parse(raw) catch |fault| return switch (fault) {
        error.InvalidSyntax => error.Invalid,
        error.UnsupportedEscape, error.ColorSchemeLimit => error.Unsupported,
    };
    if (scheme.normal) return one("normal");
    var out: Serial = .{};
    for (scheme.list()) |part| {
        if (out.len != 0) try out.add(" ");
        try out.add(switch (part) {
            .known => |keyword| @tagName(keyword),
            .custom => |ident| ident,
        });
    }
    if (scheme.only) try out.add(" only");
    return out;
}

fn fontSizeAdjust(tokens: []const []const u8, ctx: ?LengthContext) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "none")) return one("none");
    if (tokens.len > 2) return error.Invalid;
    const metric = if (tokens.len == 2) word(tokens[0], "ex-height cap-height ch-width ic-width ic-height") orelse return error.Invalid else "ex-height";
    const raw = tokens[tokens.len - 1];
    if (ctx != null and same(raw, "from-font")) return error.Unsupported;
    const value = if (same(raw, "from-font")) try one("from-font") else try nonnegativeNumber(raw, ctx);
    if (same(metric, "ex-height")) return value;
    var out = try one(metric);
    try out.add(" ");
    try out.add(value.slice());
    return out;
}

pub fn computedBorderImageOrFontAdjust(property: []const u8, input: []const u8, ctx: LengthContext) Fault!Serial {
    var storage: [8][]const u8 = undefined;
    if (same(property, "font-size-adjust")) return fontSizeAdjust(try valueTokens(input, &storage), ctx);
    // CSS Syntax ends a final unclosed function at EOF. Restrict recovery
    // to the existing bounded unquoted math path before typed validation.
    const parsed = valueTokens(input, &storage) catch |err| {
        if (err != error.Unsupported or std.mem.indexOf(u8, input, "/*") != null) return err;
        const closed = try finishTransformMath(input);
        if (closed.len == input.len) return err;
        return borderImageTokens(property, try valueTokens(closed.slice(), &storage), ctx);
    };
    return borderImageTokens(property, parsed, ctx);
}

const RadiusPart = struct {
    vals: [4]Serial = undefined,
    len: usize,
    fn item(self: *const RadiusPart, index: usize) Serial {
        if (index < self.len) return self.vals[index];
        return self.vals[if (self.len == 1) 0 else index % 2];
    }
};

fn radiusParts(raw: []const u8, limit: usize) Fault!RadiusPart {
    var storage: [8][]const u8 = undefined;
    const tokens = try valueTokens(raw, &storage);
    if (tokens.len > limit) return error.Invalid;
    var part: RadiusPart = .{ .len = tokens.len };
    for (tokens, 0..) |token, i| part.vals[i] = try length(token, false, "");
    return part;
}

fn cornerRadius(property: []const u8, raw: []const u8) Fault!Serial {
    var sep: ?usize = null;
    var depth: usize = 0;
    var index: usize = 0;
    while (index < raw.len) : (index += 1) {
        const byte = raw[index];
        if (std.mem.startsWith(u8, raw[index..], "/*")) {
            const skip = std.mem.indexOf(u8, raw[index + 2 ..], "*/") orelse return error.Invalid;
            index += skip + 3;
        } else if (byte == '(') depth += 1 else if (byte == ')') {
            if (depth == 0) return error.Invalid;
            depth -= 1;
        } else if (byte == '/' and depth == 0) {
            if (sep != null) return error.Invalid;
            sep = index;
        }
    }
    if (depth != 0) return error.Invalid;
    var buf: [8][]const u8 = undefined;
    const is_whole = same(property, "border-radius");
    const is_edge = word(property, "border-top-radius border-bottom-radius border-left-radius border-right-radius border-block-start-radius border-block-end-radius border-inline-start-radius border-inline-end-radius") != null;
    if (sep == null) {
        const tokens = try valueTokens(raw, &buf);
        if (tokens.len == 1) if (word(tokens[0], common_keywords)) |wide| return one(wide);
    } else if (!is_whole and !is_edge) return error.Invalid;
    const horiz = try radiusParts(if (sep) |slash| raw[0..slash] else raw, if (is_whole) 4 else 2);
    var out = try emitSides(horiz.vals[0..horiz.len], is_whole);
    if (sep) |slash| {
        const vert = try radiusParts(raw[slash + 1 ..], if (is_whole) 4 else 2);
        for (0..(if (is_whole) @as(usize, 4) else 2)) |i| {
            if (!sameSerial(horiz.item(i), vert.item(i))) {
                try out.add(" / ");
                const vertical_text = try emitSides(vert.vals[0..vert.len], is_whole);
                try out.add(vertical_text.slice());
                break;
            }
        }
    }
    return out;
}

// CSS Easing 2 and CSS Animations: list separators are only top-level.
const CssList = struct {
    rest: []const u8,
    exhausted: bool = false,
    string_terms: bool = false,

    fn next(self: *CssList) Fault!?[]const u8 {
        if (self.exhausted) return null;
        var depth: usize = 0;
        var i: usize = 0;
        while (i < self.rest.len) : (i += 1) {
            const ch = self.rest[i];
            switch (ch) {
                '(' => {
                    depth += 1;
                    if (depth > 8) return error.Unsupported;
                },
                ')' => {
                    if (depth == 0) return error.Invalid;
                    depth -= 1;
                },
                ',' => if (depth == 0) {
                    const item = std.mem.trim(u8, self.rest[0..i], css_space);
                    if (item.len == 0) return error.Invalid;
                    self.rest = self.rest[i + 1 ..];
                    return item;
                },
                '"', '\'' => if (self.string_terms) {
                    var consumed: usize = 0;
                    _ = try decodeQuoted(self.rest[i..], &consumed);
                    i += consumed - 1;
                } else return error.Unsupported,
                '\\' => if (self.string_terms and i + 1 < self.rest.len) {
                    i += 1;
                } else return error.Unsupported,
                else => {},
            }
        }
        if (depth != 0) return error.Invalid;
        self.exhausted = true;
        const item = std.mem.trim(u8, self.rest, css_space);
        return if (item.len == 0) error.Invalid else item;
    }
};

fn easingNumber(raw: []const u8, out: *Serial, bounded: bool, steps: bool, minimum: f64) Fault!void {
    if (number(raw)) |n| {
        if (bounded and (n < 0 or n > 1) or steps and (n < minimum or @trunc(n) != n)) return error.Invalid;
        if (steps and std.mem.indexOfAny(u8, raw, ".eE") != null) return error.Invalid;
        return out.num(n);
    }
    if (same(raw, "sibling-index()") or same(raw, "sibling-count()")) return out.add(try lowerEasingTreeKeyword(raw));
    if (try calc(raw)) |e| {
        if (e.tag != .number) return error.Invalid;
        return e.emit(out, true);
    }
    // Context-dependent typed math is not rejected as bad syntax.
    if (std.ascii.startsWithIgnoreCase(raw, "sign(")) {
        var parser: Calc = .{ .raw = raw };
        const expr = try parser.primary();
        if (parser.pos != raw.len or expr.tag != .number) return error.Invalid;
        return expr.emit(out, false);
    }
    if (std.mem.indexOfScalar(u8, raw, '(')) |open| {
        // A number followed by parentheses is not a CSS function token.
        const name = std.mem.trimEnd(u8, raw[0..open], css_space);
        if (!nameWord(name)) return error.Invalid;
        return if (same(name, "var") or same(name, "env") or same(name, "calc") or
            word(name, "min max clamp round mod rem abs hypot log exp sqrt pow sin cos tan asin acos atan atan2") != null)
            error.Unsupported
        else
            error.Invalid;
    }
    return error.Invalid;
}

fn lowerEasingTreeKeyword(raw: []const u8) Fault![]const u8 {
    return word(raw, "sibling-index() sibling-count()") orelse error.Invalid;
}

fn easingPart(raw: []const u8, out: *Serial, context: ?LengthContext) Fault!void {
    if (word(raw, "linear ease ease-in ease-out ease-in-out")) |v| return out.add(v);
    if (same(raw, "step-start")) return out.add("steps(1, start)");
    if (same(raw, "step-end")) return out.add("steps(1)");
    const open = std.mem.indexOfScalar(u8, raw, '(') orelse return error.Invalid;
    if (raw[raw.len - 1] != ')') return error.Invalid;
    const kind = word(raw[0..open], "steps cubic-bezier linear") orelse return error.Invalid;
    var args: CssList = .{ .rest = raw[open + 1 .. raw.len - 1] };
    try out.add(kind);
    try out.add("(");
    if (same(kind, "steps")) {
        const quantity = (try args.next()) orelse return error.Invalid;
        const position = if (try args.next()) |s| word(s, "start end jump-start jump-end jump-both jump-none") orelse return error.Invalid else "end";
        if (try args.next() != null) return error.Invalid;
        const minimum: f64 = if (same(position, "jump-none")) 2 else 1;
        if (context != null and number(quantity) == null) {
            // Only resolve math after the specified grammar establishes the
            // dimension. CSS integer ranges clamp computed math, not literals.
            var proof: Serial = .{};
            try easingNumber(quantity, &proof, false, true, minimum);
            const count = @floor((try integerMath(quantity, context.?)) + 0.5);
            try out.num(std.math.clamp(count, minimum, 2147483647));
        } else {
            try easingNumber(quantity, out, false, true, minimum);
        }
        if (!same(position, "end") and !same(position, "jump-end")) {
            try out.add(", ");
            try out.add(position);
        }
    } else if (same(kind, "cubic-bezier")) {
        for (0..4) |i| {
            const arg = (try args.next()) orelse return error.Invalid;
            if (i > 0) try out.add(", ");
            const bounded = i == 0 or i == 2;
            if (context != null and number(arg) == null) {
                var proof: Serial = .{};
                try easingNumber(arg, &proof, bounded, false, 0);
                const coordinate = try numeric(arg, context.?);
                try out.num(if (bounded) std.math.clamp(coordinate, 0, 1) else coordinate);
            } else {
                try easingNumber(arg, out, bounded, false, 0);
            }
        }
        if (try args.next() != null) return error.Invalid;
    } else {
        // Serialize normalized linear easing stops. The positions are
        // monotone, and unspecified runs distribute evenly.
        var stops: [32]struct { value: f64, percent: ?f64 } = undefined;
        var n: usize = 0;
        while (try args.next()) |arg| {
            var buf: [4][]const u8 = undefined;
            const tokens = try valueTokens(arg, &buf);
            if (tokens.len > 3) return error.Invalid;
            var value: ?f64 = null;
            var positions: [2]f64 = undefined;
            var count: usize = 0;
            for (tokens) |v| {
                if (std.mem.endsWith(u8, v, "%")) {
                    if (count == positions.len) return error.Invalid;
                    positions[count] = number(v[0 .. v.len - 1]) orelse return error.Invalid;
                    count += 1;
                } else {
                    if (value != null) return error.Invalid;
                    value = number(v) orelse return if (deferred(v) or std.ascii.startsWithIgnoreCase(v, "calc(")) error.Unsupported else error.Invalid;
                }
            }
            if (n + @max(1, count) > stops.len) return error.Unsupported;
            const output = value orelse return error.Invalid;
            stops[n] = .{ .value = output, .percent = if (count == 0) null else positions[0] };
            n += 1;
            if (count == 2) {
                stops[n] = .{ .value = output, .percent = positions[1] };
                n += 1;
            }
        }
        if (n < 2) return error.Invalid;
        if (stops[0].percent == null) stops[0].percent = 0;
        if (stops[n - 1].percent == null) stops[n - 1].percent = 100;
        var last: usize = 0;
        for (1..n) |i| if (stops[i].percent) |p| {
            const left = stops[last].percent.?;
            const right = @max(p, left);
            for (last + 1..i + 1) |j| {
                stops[j].percent = left + (right - left) * @as(f64, @floatFromInt(j - last)) / @as(f64, @floatFromInt(i - last));
            }
            last = i;
        };
        for (stops[0..n], 0..) |stop, i| {
            if (i != 0) try out.add(", ");
            try out.num(stop.value);
            try out.add(" ");
            try out.num(stop.percent.?);
            try out.add("%");
        }
    }
    return out.add(")");
}

pub fn easingList(input: []const u8, context: ?LengthContext) Fault!Serial {
    if (word(std.mem.trim(u8, input, css_space), common_keywords)) |wide| return one(wide);
    var list: CssList = .{ .rest = input };
    var out: Serial = .{};
    for (0..24) |i| {
        const item = (try list.next()) orelse return out;
        if (i > 0) try out.add(", ");
        try easingPart(item, &out, context);
    }
    return error.Unsupported;
}

fn emitAnimationIdent(out: *Serial, value: []const u8) Fault!void {
    for (value, 0..) |ch, j| {
        if (ch < 0x20 or ch == 0x7f or (j == 0 and std.ascii.isDigit(ch)) or
            (j == 1 and value[0] == '-' and std.ascii.isDigit(ch))) return error.Unsupported;
        if (!(std.ascii.isAlphanumeric(ch) or ch >= 0x80 or ch == '-' and value.len != 1 or ch == '_')) try out.add("\\");
        try out.add(&.{ch});
    }
}

fn animationName(input: []const u8) Fault!Serial {
    var rest = std.mem.trim(u8, input, css_space);
    if (word(rest, common_keywords)) |wide| return one(wide);
    var out: Serial = .{};
    for (0..24) |i| {
        if (rest.len == 0) return error.Invalid;
        if (i > 0) try out.add(", ");
        if (rest[0] == '"' or rest[0] == '\'') {
            var end: usize = 0;
            const decoded = try decodeQuoted(rest, &end);
            if (decoded.len == 0) return error.Invalid;
            if (word(decoded.slice(), common_keywords ++ " default none") != null) {
                try emitQuoted(&out, decoded.slice());
            } else {
                try emitAnimationIdent(&out, decoded.slice());
            }
            rest = std.mem.trimStart(u8, rest[end..], css_space);
            if (rest.len == 0) return out;
            if (rest[0] != ',') return error.Invalid;
            rest = std.mem.trimStart(u8, rest[1..], css_space);
        } else {
            var end: usize = 0;
            while (end < rest.len and rest[end] != ',') : (end += 1) {
                if (rest[end] == '\\' and end + 1 < rest.len) end += 1;
            }
            const item = std.mem.trim(u8, rest[0..end], css_space);
            if (word(item, "none")) |none| {
                try out.add(none);
            } else if (std.mem.indexOfScalar(u8, item, '\\') != null) {
                // Round-trip the simple escaped identifier tokens that
                // CSSOM itself emits. Numeric escapes still fail closed.
                var cursor: usize = 0;
                var decoded: Serial = .{};
                while (cursor < item.len) : (cursor += 1) {
                    const c = item[cursor];
                    if (c == '\\') {
                        cursor += 1;
                        if (cursor == item.len or std.ascii.isHex(item[cursor]) or
                            std.mem.indexOfScalar(u8, "\n\r\x0c", item[cursor]) != null) return error.Unsupported;
                        try decoded.add(item[cursor..][0..1]);
                    } else if (std.ascii.isAlphanumeric(c) or c >= 0x80 or c == '-' or c == '_') {
                        try decoded.add(item[cursor..][0..1]);
                    } else return error.Invalid;
                }
                if (word(decoded.slice(), common_keywords ++ " default none") != null) return error.Unsupported;
                try emitAnimationIdent(&out, decoded.slice());
            } else {
                if (deferred(item)) return error.Unsupported;
                if (!nameWord(item) or word(item, common_keywords ++ " default") != null) return error.Invalid;
                try out.add(item);
            }
            if (end == rest.len) return out;
            rest = std.mem.trimStart(u8, rest[end + 1 ..], css_space);
        }
    }
    return error.Unsupported;
}

fn sortedFlags(tokens: []const []const u8, ordered: []const u8, exclusive: []const u8) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], exclusive)) return one(exclusive);
    var set: u8 = 0;
    for (tokens) |value| {
        var cursor = std.mem.tokenizeScalar(u8, ordered, ' ');
        var bit: u8 = 1;
        while (cursor.next()) |choice| : (bit <<= 1) {
            if (same(choice, value)) {
                if (set & bit != 0) return error.Invalid;
                set |= bit;
                break;
            }
        } else return error.Invalid;
    }
    var out: Serial = .{};
    var cursor = std.mem.tokenizeScalar(u8, ordered, ' ');
    var bit: u8 = 1;
    while (cursor.next()) |choice| : (bit <<= 1) {
        if (set & bit == 0) continue;
        if (out.len != 0) try out.add(" ");
        try out.add(choice);
    }
    return out;
}

fn whiteSpace(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1) if (word(tokens[0], "normal nowrap pre pre-line pre-wrap break-spaces")) |alias| return one(alias);
    var collapse: ?[]const u8 = null;
    var wrapping: ?[]const u8 = null;
    var trim_values: [4][]const u8 = undefined;
    var trimmed: usize = 0;
    for (tokens) |token| {
        if (word(token, "collapse discard preserve preserve-breaks preserve-spaces break-spaces")) |mode| {
            if (collapse != null) return error.Invalid;
            collapse = mode;
        } else if (word(token, "wrap nowrap")) |mode| {
            if (wrapping != null) return error.Invalid;
            wrapping = mode;
        } else if (word(token, "none discard-before discard-after discard-inner")) |mode| {
            if (trimmed == trim_values.len) return error.Invalid;
            trim_values[trimmed] = mode;
            trimmed += 1;
        } else return error.Invalid;
    }
    const c = collapse orelse "collapse";
    const w = wrapping orelse "wrap";
    const t = if (trimmed == 0) try one("none") else try sortedFlags(trim_values[0..trimmed], "discard-before discard-after discard-inner", "none");
    if (same(t.slice(), "none")) {
        if (same(c, "collapse")) return one(if (same(w, "wrap")) "normal" else "nowrap");
        if (same(c, "preserve")) return one(if (same(w, "wrap")) "pre-wrap" else "pre");
        if (same(c, "preserve-breaks") and same(w, "wrap")) return one("pre-line");
        if (same(c, "break-spaces") and same(w, "wrap")) return one(c);
    }
    var result: Serial = .{};
    if (!same(c, "collapse")) try result.add(c);
    if (!same(w, "wrap")) {
        if (result.len != 0) try result.add(" ");
        try result.add(w);
    }
    if (!same(t.slice(), "none")) {
        if (result.len != 0) try result.add(" ");
        try result.add(t.slice());
    }
    return result;
}

pub fn computedOverflowClipMargin(input: []const u8, ctx: LengthContext) Fault!Serial {
    var storage: [8][]const u8 = undefined;
    return overflowClipMargin(try valueTokens(input, &storage), ctx);
}

fn overflowClipMargin(tokens: []const []const u8, ctx: ?LengthContext) Fault!Serial {
    var box: ?[]const u8 = null;
    var amount: ?Serial = null;
    for (tokens) |token| {
        if (word(token, "content-box padding-box border-box")) |mode| {
            if (box != null) return error.Invalid;
            box = mode;
        } else {
            if (amount != null) return error.Invalid;
            try noPercent(token);
            if (std.mem.indexOfScalar(u8, token, '(')) |open| {
                const name = token[0..open];
                if (!same(name, "calc") and word(name, "var env min max clamp round mod rem") == null)
                    return error.Invalid;
            }
            amount = if (ctx) |c| try resolveLength(token, c, false, null) else try length(token, true, "");
        }
    }
    const v = amount orelse try one("0px");
    const mode = box orelse "padding-box";
    if (same(mode, "padding-box")) return v;
    var out = try one(mode);
    if (!same(v.slice(), "0px")) {
        try out.add(" ");
        try out.add(v.slice());
    }
    return out;
}

// CSS Inline 3: the two edge values are ordered. Omitted under-edges
// repeat ideographic values; otherwise the absent edge is text.
fn textBoxEdge(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 0 or tokens.len > 2) return error.Invalid;
    if (tokens.len == 1) return one(word(tokens[0], "auto text cap ex alphabetic ideographic ideographic-ink") orelse return error.Invalid);
    const over = word(tokens[0], "text cap ex ideographic ideographic-ink") orelse return error.Invalid;
    const under = word(tokens[1], "text alphabetic ideographic ideographic-ink") orelse return error.Invalid;
    if (same(over, under) or same(under, "text") and word(over, "cap ex") != null) return one(over);
    if (same(over, "text") and same(under, "alphabetic")) return one(under);
    var result = try one(over);
    try result.add(" ");
    try result.add(under);
    return result;
}

fn textBox(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "normal")) return one("normal");
    var trim_mode: ?[]const u8 = null;
    var remaining: []const []const u8 = tokens;
    if (word(tokens[0], "none trim-start trim-end trim-both")) |m| {
        trim_mode = m;
        remaining = tokens[1..];
    } else if (tokens.len > 1) {
        if (word(tokens[tokens.len - 1], "none trim-start trim-end trim-both")) |m| {
            trim_mode = m;
            remaining = tokens[0 .. tokens.len - 1];
        }
    }
    const edge = if (remaining.len == 0) try one("auto") else try textBoxEdge(remaining);
    const mode = trim_mode orelse "trim-both";
    if (same(edge.slice(), "auto")) return one(if (same(mode, "none")) "normal" else mode);
    if (same(mode, "trim-both")) return edge;
    var result = try one(mode);
    try result.add(" ");
    try result.add(edge.slice());
    return result;
}

// CSS Grid 2: tokenize area rows by code-point classes, normalize dot
// runs, require equal row lengths and a rectangle for every named area.
fn templateAreas(raw: []const u8) Fault!Serial {
    var rest = std.mem.trim(u8, raw, css_space);
    if (word(rest, common_keywords ++ " none")) |keyword| return one(keyword);
    var decoded: [16]Serial = undefined;
    var rows: [16][32][]const u8 = undefined;
    var row_count: usize = 0;
    var columns: usize = 0;
    while (rest.len != 0) {
        if (row_count == rows.len) return error.Unsupported;
        var end: usize = 0;
        decoded[row_count] = try decodeQuoted(rest, &end);
        const row = decoded[row_count].slice();
        var cursor: usize = 0;
        var n: usize = 0;
        while (cursor < row.len) {
            if (std.mem.indexOfScalar(u8, css_space, row[cursor]) != null) {
                cursor += 1;
                continue;
            }
            if (n == rows[row_count].len) return error.Unsupported;
            const start = cursor;
            if (row[cursor] == '.') {
                while (cursor < row.len and row[cursor] == '.') : (cursor += 1) {}
                rows[row_count][n] = ".";
            } else {
                while (cursor < row.len and (std.ascii.isAlphanumeric(row[cursor]) or row[cursor] == '_' or row[cursor] == '-' or row[cursor] >= 0x80)) : (cursor += 1) {}
                if (cursor == start) return error.Invalid;
                rows[row_count][n] = row[start..cursor];
            }
            n += 1;
        }
        if (n == 0 or (row_count > 0 and columns != n)) return error.Invalid;
        columns = n;
        row_count += 1;
        rest = std.mem.trimStart(u8, rest[end..], css_space);
    }
    if (row_count == 0) return error.Invalid;
    for (rows[0..row_count], 0..) |row, y| for (row[0..columns], 0..) |cell, x| {
        if (std.mem.eql(u8, cell, ".")) continue;
        // The top-left occurrence defines the rectangle; verify every
        // cell inside it, and reject the name anywhere else.
        if ((x > 0 and std.mem.eql(u8, rows[y][x - 1], cell)) or (y > 0 and std.mem.eql(u8, rows[y - 1][x], cell))) continue;
        var right = x + 1;
        while (right < columns and std.mem.eql(u8, rows[y][right], cell)) : (right += 1) {}
        var bottom = y + 1;
        while (bottom < row_count and std.mem.eql(u8, rows[bottom][x], cell)) : (bottom += 1) {}
        for (rows[0..row_count], 0..) |other, oy| for (other[0..columns], 0..) |check, ox| {
            const in_area = oy >= y and oy < bottom and ox >= x and ox < right;
            if (std.mem.eql(u8, cell, check) != in_area) return error.Invalid;
        };
    };
    var out: Serial = .{};
    for (rows[0..row_count], 0..) |row, y| {
        if (y > 0) try out.add(" ");
        try out.add("\"");
        for (row[0..columns], 0..) |cell, x| {
            if (x > 0) try out.add(" ");
            try out.add(cell);
        }
        try out.add("\"");
    }
    return out;
}
fn integerRangeToken(raw: []const u8, minimum: f64) Fault!Serial {
    if (try calc(raw)) |e| {
        if (e.tag != .number) return error.Invalid;
        var out: Serial = .{};
        try e.emit(&out, true);
        return out;
    }
    const n = number(raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    if (n < minimum or std.mem.indexOfAny(u8, raw, ".eE") != null) return error.Invalid;
    var out: Serial = .{};
    try out.num(n);
    return out;
}

fn hyphenLimit(tokens: []const []const u8, line: bool) Fault!Serial {
    if (line) {
        if (tokens.len != 1) return error.Invalid;
        if (same(tokens[0], "no-limit")) return one("no-limit");
        return integerRangeToken(tokens[0], 0);
    }
    if (tokens.len > 3) return error.Invalid;
    var v: [3]Serial = undefined;
    for (tokens, 0..) |t, i| v[i] = if (same(t, "auto")) try one("auto") else try integerRangeToken(t, 0);
    if (tokens.len == 1) return v[0];
    if (tokens.len == 2) v[2] = v[1];
    if (same(v[0].slice(), "auto") and same(v[1].slice(), "auto") and same(v[2].slice(), "auto")) return v[0];
    var out = v[0];
    try out.add(" ");
    try out.add(v[1].slice());
    if (!sameSerial(v[1], v[2])) {
        try out.add(" ");
        try out.add(v[2].slice());
    }
    return out;
}

fn initialLetter(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "normal")) return one("normal");
    if (tokens.len > 2) return error.Invalid;
    const reverse = tokens.len == 2 and word(tokens[0], "drop raise") != null;
    const first = tokens[@intFromBool(reverse)];
    var out: Serial = .{};
    if (try calc(first)) |e| {
        if (e.tag != .number) return error.Invalid;
        try e.emit(&out, true);
    } else {
        const height = number(first) orelse return error.Invalid;
        if (height < 1) return error.Invalid;
        try out.num(height);
    }
    if (tokens.len == 2) {
        const second = tokens[@intFromBool(!reverse)];
        try out.add(" ");
        if (word(second, "drop raise")) |w| {
            try out.add(w);
        } else {
            const sink = try integerRangeToken(second, 1);
            try out.add(sink.slice());
        }
    }
    return out;
}

fn customList(name: []const u8, raw: []const u8) Fault!Serial {
    const transition = same(name, "transition-property");
    const exclusive = if (transition) "none" else "auto";
    if (word(std.mem.trim(u8, raw, css_space), common_keywords ++ " auto none")) |whole| {
        if (word(whole, common_keywords) != null or same(whole, exclusive)) return one(whole);
        // 'auto' is an ordinary custom-ident in transition-property;
        // 'none' is disallowed in will-change as a feature name.
        if (!transition) return error.Invalid;
    }
    var list: CssList = .{ .rest = raw };
    var out: Serial = .{};
    while (try list.next()) |item| {
        if (word(item, common_keywords ++ " default") != null or same(item, exclusive)) return error.Invalid;
        if (!transition and word(item, "none all will-change") != null) return error.Invalid;
        if (!nameWord(item)) return if (deferred(item)) error.Unsupported else error.Invalid;
        if (out.len != 0) try out.add(", ");
        if (word(item, if (transition) "all" else "scroll-position contents")) |kw| {
            try out.add(kw);
        } else try out.add(item);
    }
    return out;
}

fn animationRange(name: []const u8, raw: []const u8) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords)) |wide| return one(wide);
    var list: CssList = .{ .rest = raw };
    var out: Serial = .{};
    while (try list.next()) |item| {
        var a: [3][]const u8 = undefined;
        const tokens = try valueTokens(item, &a);
        if (tokens.len > 2) return error.Invalid;
        if (out.len != 0) try out.add(", ");
        if (same(tokens[0], "normal")) {
            if (tokens.len != 1) return error.Invalid;
            try out.add("normal");
        } else if (word(tokens[0], "cover contain entry exit entry-crossing exit-crossing")) |range| {
            try out.add(range);
            if (tokens.len == 2) {
                const size = try length(tokens[1], true, "");
                if (!same(size.slice(), if (same(name, "animation-range-end")) "100%" else "0%")) {
                    try out.add(" ");
                    try out.add(size.slice());
                }
            }
        } else {
            if (tokens.len != 1) return error.Invalid;
            const size = try length(tokens[0], true, "");
            try out.add(size.slice());
        }
    }
    return out;
}
// CSS Grid 2 §7.2: one bounded grammar for authored tracks and computed
// implicit-track sizes. It does not invent used layout sizes.
const Track = struct { value: Serial, fixed: bool };

fn trackFunction(raw: []const u8, name: []const u8) ?[]const u8 {
    if (raw.len <= name.len + 1 or !same(raw[0..name.len], name) or raw[name.len] != '(' or raw[raw.len - 1] != ')') return null;
    return raw[name.len + 1 .. raw.len - 1];
}
fn trackLength(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    return if (ctx) |c| resolveLength(raw, c, true, null) else length(raw, false, "");
}
fn trackBreadth(raw: []const u8, ctx: ?LengthContext, allow_flex: bool) Fault!Track {
    if (trackFunction(raw, "fit-content") != null or trackFunction(raw, "minmax") != null) return error.Invalid;
    if (word(raw, "auto min-content max-content")) |key| return .{ .value = try one(key), .fixed = false };
    if (raw.len > 2 and same(raw[raw.len - 2 ..], "fr")) {
        if (!allow_flex) return error.Invalid;
        const n = number(raw[0 .. raw.len - 2]) orelse return error.Invalid;
        if (n < 0) return error.Invalid;
        var v: Serial = .{};
        try v.num(n);
        try v.add("fr");
        return .{ .value = v, .fixed = false };
    }
    return .{ .value = try trackLength(raw, ctx), .fixed = true };
}
fn trackSize(raw: []const u8, ctx: ?LengthContext) Fault!Track {
    if (trackFunction(raw, "fit-content")) |body| {
        const v = try trackLength(std.mem.trim(u8, body, css_space), ctx);
        var out = try one("fit-content(");
        try out.add(v.slice());
        try out.add(")");
        return .{ .value = out, .fixed = false };
    }
    if (trackFunction(raw, "minmax")) |body| {
        var args: CssList = .{ .rest = body };
        const low = try trackBreadth((try args.next()) orelse return error.Invalid, ctx, false);
        const high = try trackBreadth((try args.next()) orelse return error.Invalid, ctx, true);
        if (try args.next() != null) return error.Invalid;
        var out = try one("minmax(");
        try out.add(low.value.slice());
        try out.add(", ");
        try out.add(high.value.slice());
        try out.add(")");
        return .{ .value = out, .fixed = low.fixed or high.fixed };
    }
    if (trackFunction(raw, "repeat") != null) return error.Invalid;
    return trackBreadth(raw, ctx, true);
}
const Tracks = struct { value: Serial, fixed: bool, count: usize };

fn trackSkip(input: []const u8) Fault![]const u8 {
    var rest = std.mem.trimStart(u8, input, css_space);
    while (std.mem.startsWith(u8, rest, "/*")) {
        const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.Invalid;
        rest = std.mem.trimStart(u8, rest[end + 2 ..], css_space);
    }
    return rest;
}
fn trackNames(out: *Serial, group: []const u8, keep_empty: bool) Fault!void {
    var names: Tokens = .{ .raw = group };
    var first = true;
    while (names.next() catch return error.Unsupported) |name| {
        if (deferred(name)) return error.Unsupported;
        if (!nameWord(name) or word(name, common_keywords ++ " auto span default") != null) return error.Invalid;
        if (first) {
            if (out.len != 0) try out.add(" ");
            try out.add("[");
        } else try out.add(" ");
        first = false;
        try out.add(name);
    }
    if (!first) {
        try out.add("]");
    } else if (keep_empty) {
        if (out.len != 0) try out.add(" ");
        try out.add("[]");
    }
}
fn trackRepeatInteger(raw: []const u8, context: ?LengthContext) Fault!Serial {
    const specified_count = try integerRangeToken(raw, 1);
    // The specified serial retains calc(). A computed track list resolves
    // the same typed number as integer grid placement and clamps its range.
    const c = context orelse return specified_count;
    if (number(specified_count.slice()) != null) return specified_count;
    const computed_count = try gridInteger(raw, c);
    const n = number(computed_count.slice()) orelse return error.Unsupported;
    return if (n < 1) one("1") else computed_count;
}

fn trackList(input: []const u8, ctx: ?LengthContext, template: bool, nested: bool) Fault!Tracks {
    var rest = try trackSkip(input);
    var result: Tracks = .{ .value = .{}, .fixed = true, .count = 0 };
    if (template and !nested and same(std.mem.trimEnd(u8, rest, css_space), "none"))
        return .{ .value = try one("none"), .fixed = false, .count = 0 };
    var auto_repeat = false;
    var prev_names = false;
    for (0..40) |_| {
        if (rest.len == 0) {
            if (result.count == 0 or (auto_repeat and !result.fixed)) return error.Invalid;
            return result;
        }
        if (rest[0] == '[') {
            if (!template or prev_names) return error.Invalid;
            const close = std.mem.indexOfScalar(u8, rest, ']') orelse return error.Invalid;
            try trackNames(&result.value, rest[1..close], false);
            rest = try trackSkip(rest[close + 1 ..]);
            prev_names = true;
            continue;
        }
        prev_names = false;
        var depth: u8 = 0;
        var end: usize = 0;
        while (end < rest.len) : (end += 1) {
            const ch = rest[end];
            if (depth == 0 and (std.ascii.isWhitespace(ch) or ch == '[' or std.mem.startsWith(u8, rest[end..], "/*"))) break;
            if (ch == '(') {
                if (depth == 8) return error.Unsupported;
                depth += 1;
            } else if (ch == ')') {
                if (depth == 0) return error.Invalid;
                depth -= 1;
            }
        }
        if (depth != 0 or end == 0) return error.Invalid;
        const raw = rest[0..end];
        rest = try trackSkip(rest[end..]);
        if (result.value.len != 0) try result.value.add(" ");
        if (trackFunction(raw, "repeat")) |body| {
            if (!template or nested) return error.Invalid;
            var args: CssList = .{ .rest = body };
            const count = (try args.next()) orelse return error.Invalid;
            const tracks = (try args.next()) orelse return error.Invalid;
            if (try args.next() != null) return error.Invalid;
            const auto = word(count, "auto-fill auto-fit");
            if (auto != null and auto_repeat) return error.Invalid;
            auto_repeat = auto_repeat or auto != null;
            const multiplier = if (auto) |key| try one(key) else try trackRepeatInteger(count, ctx);
            const inner = try trackList(tracks, ctx, true, true);
            try result.value.add("repeat(");
            try result.value.add(multiplier.slice());
            try result.value.add(", ");
            try result.value.add(inner.value.slice());
            try result.value.add(")");
            result.fixed = result.fixed and inner.fixed;
        } else {
            const v = try trackSize(raw, ctx);
            try result.value.add(v.value.slice());
            result.fixed = result.fixed and v.fixed;
        }
        result.count += 1;
    }
    return error.Unsupported;
}
fn subgridNameList(raw: []const u8, inside_repeat: bool) Fault!Serial {
    var rest = try trackSkip(raw);
    var out: Serial = .{};
    var saw_auto = false;
    for (0..40) |_| {
        if (rest.len == 0) {
            if (inside_repeat and out.len == 0) return error.Invalid;
            return out;
        }
        if (rest[0] == '[') {
            const end = std.mem.indexOfScalar(u8, rest, ']') orelse return error.Invalid;
            try trackNames(&out, rest[1..end], true);
            rest = try trackSkip(rest[end + 1 ..]);
            continue;
        }
        const end = try trackTokenEnd(rest);
        if (end == 0) return error.Invalid;
        const term = rest[0..end];
        const body = trackFunction(term, "repeat") orelse return if (deferred(term)) error.Unsupported else error.Invalid;
        if (inside_repeat) return error.Invalid;
        var args: CssList = .{ .rest = body };
        const count = (try args.next()) orelse return error.Invalid;
        const raw_names = (try args.next()) orelse return error.Invalid;
        if (try args.next() != null) return error.Invalid;
        const auto = same(count, "auto-fill");
        if (same(count, "auto-fit") or (auto and saw_auto)) return error.Invalid;
        saw_auto = saw_auto or auto;
        const multiplier = if (auto) try one("auto-fill") else try integerRangeToken(count, 1);
        const names = try subgridNameList(raw_names, true);
        if (out.len != 0) try out.add(" ");
        try out.add("repeat(");
        try out.add(multiplier.slice());
        try out.add(", ");
        try out.add(names.slice());
        try out.add(")");
        rest = try trackSkip(rest[end..]);
    }
    return error.Unsupported;
}
pub fn gridTrackValue(name: []const u8, raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const template = word(name, "grid-template-rows grid-template-columns") != null;
    const trimmed = try trackSkip(raw);
    if (word(std.mem.trimEnd(u8, trimmed, css_space), common_keywords)) |v| return one(v);
    if (template and trimmed.len >= 7 and same(trimmed[0..7], "subgrid") and
        (trimmed.len == 7 or std.ascii.isWhitespace(trimmed[7]) or trimmed[7] == '[' or
            std.mem.startsWith(u8, trimmed[7..], "/*")))
    {
        if (ctx != null) return error.Unsupported; // Actual used inherited tracks need a layout box.
        var out = try one("subgrid");
        const names = try subgridNameList(trimmed[7..], false);
        if (names.len != 0) try joinPosition(&out, names);
        return out;
    }
    return (try trackList(trimmed, ctx, template, false)).value;
}
fn tableSpacing(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    var parts: [8][]const u8 = undefined;
    const n = try tokenList(raw, &parts);
    if (n > 2) return error.Invalid;
    if (n == 1) if (word(parts[0], common_keywords)) |w| return one(w);
    const a = try noPercentLength(parts[0], ctx, "");
    if (n == 1) return a;
    const b = try noPercentLength(parts[1], ctx, "");
    return collapsePair(a, b);
}
pub fn computedTableSpacing(raw: []const u8, ctx: LengthContext) Fault!Serial {
    return tableSpacing(raw, ctx);
}

fn marginTrim(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1) return one(word(tokens[0], "none block block-start block-end") orelse return error.Invalid);
    if (tokens.len != 2) return error.Invalid;
    const a = word(tokens[0], "block-start block-end") orelse return error.Invalid;
    const b = word(tokens[1], "block-start block-end") orelse return error.Invalid;
    return if (!same(a, b)) one("block") else error.Invalid;
}
fn customNames(tokens: []const []const u8, property: []const u8) Fault!Serial {
    const group = same(property, "view-transition-group");
    if (group and tokens.len != 1) return error.Invalid;
    if (tokens.len == 1 and same(tokens[0], "none")) return one("none");
    if (group) if (word(tokens[0], "nearest contain normal")) |key| return one(key);
    var out: Serial = .{};
    for (tokens) |t| {
        if (deferred(t)) return error.Unsupported;
        if (!nameWord(t) or word(t, common_keywords ++ " default none") != null) return error.Invalid;
        if (out.len != 0) try out.add(" ");
        try out.add(t);
    }
    return out;
}
fn textFitValue(tokens: []const []const u8, ctx: ?LengthContext) Fault!Serial {
    if (tokens.len == 1 and same(tokens[0], "none")) return one("none");
    const op = word(tokens[0], "grow shrink") orelse return error.Invalid;
    if (tokens.len > 3) return error.Invalid;
    var out = try one(op);
    var i: usize = 1;
    if (tokens.len > i) if (word(tokens[i], "consistent per-line per-line-all")) |mode| {
        if (ctx == null or !same(mode, "consistent")) {
            try out.add(" ");
            try out.add(mode);
        }
        i += 1;
    };
    if (tokens.len > i) {
        if (tokens.len != i + 1) return error.Invalid;
        const suffixes = tokens[i];
        if (suffixes.len < 2 or suffixes[suffixes.len - 1] != '%') return if (deferred(suffixes)) error.Unsupported else error.Invalid;
        const n = number(suffixes[0 .. suffixes.len - 1]) orelse return error.Invalid;
        if (n < 0) return error.Invalid;
        try out.add(" ");
        try out.num(n);
        try out.add("%");
    }
    return out;
}
pub fn textSizeAdjust(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (word(raw, "auto none")) |value| return one(if (ctx != null and same(value, "none")) "100%" else value);
    const math = try calc(raw);
    const parsed = math orelse atom(raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    if (parsed.tag != .length_percent or !parsed.had_percent or hasLengthUnit(parsed)) return error.Invalid;
    if (math == null and parsed.coeff[@backingInt(Unit.percent)] < 0) return error.Invalid;
    if (ctx) |c| return resolveLength(raw, c, true, null);
    var out: Serial = .{};
    try parsed.emit(&out, math != null);
    return out;
}
pub fn computedTextFit(raw: []const u8, ctx: LengthContext) Fault!Serial {
    var parts: [8][]const u8 = undefined;
    const n = try tokenList(raw, &parts);
    return textFitValue(parts[0..n], ctx);
}
fn balancedWrap(tokens: []const []const u8, shorthand: bool) Fault!Serial {
    var balance = false;
    var wrap_key: ?[]const u8 = null;
    var direction: ?[]const u8 = null;
    var previous_wrap = false;
    var separated_wrap = false;
    for (tokens) |t| {
        if (same(t, "balance")) {
            if (balance) return error.Invalid;
            if (separated_wrap) return error.Invalid;
            balance = true;
            previous_wrap = true;
        } else if (word(t, "nowrap wrap wrap-reverse")) |w| {
            if (wrap_key != null) return error.Invalid;
            if (separated_wrap) return error.Invalid;
            wrap_key = w;
            previous_wrap = true;
        } else if (shorthand) {
            if (previous_wrap) separated_wrap = true;
            if (direction != null) return error.Invalid;
            direction = word(t, "row row-reverse column column-reverse") orelse return error.Invalid;
        } else return error.Invalid;
    }
    const wrap = wrap_key orelse if (balance) "wrap" else "nowrap";
    if (balance and same(wrap, "nowrap")) return error.Invalid;
    const dir = direction orelse "row";
    var out: Serial = .{};
    if (shorthand and (!same(dir, "row") or same(wrap, "nowrap"))) try out.add(dir);
    if ((!shorthand or !same(wrap, "nowrap")) and (!balance or same(wrap, "wrap-reverse"))) {
        if (out.len > 0) try out.add(" ");
        try out.add(wrap);
    }
    if (balance) {
        if (out.len > 0) try out.add(" ");
        try out.add("balance");
    }
    return out;
}
fn counterIdent(raw: []const u8) Fault!Serial {
    if (raw.len == 0) return error.Invalid;
    if (std.mem.indexOfScalar(u8, raw, '\\') == null) {
        if (!nameWord(raw) or word(raw, common_keywords ++ " none default") != null) return error.Invalid;
        return one(raw);
    }
    var out: Serial = .{};
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const ch = raw[i];
        if (ch == '\\') {
            i += 1;
            if (i == raw.len or std.ascii.isHex(raw[i]) or std.mem.indexOfScalar(u8, "\r\n\x0c", raw[i]) != null) return error.Unsupported;
            try out.add(raw[i..][0..1]);
        } else {
            if (!(std.ascii.isAlphabetic(ch) or ch >= 0x80 or ch == '_' or ch == '-' or (i > 0 and std.ascii.isDigit(ch)))) return error.Invalid;
            try out.add(raw[i..][0..1]);
        }
    }
    if (word(out.slice(), common_keywords ++ " none default") != null) return error.Invalid;
    var canonical: Serial = .{};
    try emitAnimationIdent(&canonical, out.slice());
    return canonical;
}
fn counterToken(rest: *[]const u8) Fault!?[]const u8 {
    rest.* = try trackSkip(rest.*);
    if (rest.len == 0) return null;
    var depth: u8 = 0;
    var end: usize = 0;
    while (end < rest.len) : (end += 1) {
        const ch = rest.*[end];
        if (depth == 0 and (std.ascii.isWhitespace(ch) or std.mem.startsWith(u8, rest.*[end..], "/*"))) break;
        if (ch == '\\') {
            end += 1;
            if (end == rest.len) return error.Invalid;
        } else if (ch == '(') {
            if (depth == 8) return error.Unsupported;
            depth += 1;
        } else if (ch == ')') {
            if (depth == 0) return error.Invalid;
            depth -= 1;
        }
    }
    if (depth != 0) return error.Invalid;
    const tok = rest.*[0..end];
    rest.* = rest.*[end..];
    return tok;
}
fn counterNumber(t: []const u8) bool {
    if (trackFunction(t, "calc") != null) return true;
    const head = if (t.len >= 2 and (t[0] == '+' or t[0] == '-')) t[1] else t[0];
    return std.ascii.isDigit(head) or head == '.';
}
pub fn counterValue(name: []const u8, raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    var remaining = raw;
    var token = (try counterToken(&remaining)) orelse return error.Invalid;
    if (word(token, common_keywords ++ " none")) |key| {
        if (try counterToken(&remaining) != null) return error.Invalid;
        return one(key);
    }
    var out: Serial = .{};
    for (0..24) |_| {
        if (out.len != 0) try out.add(" ");
        const reversed = trackFunction(token, "reversed");
        if (reversed != null and !same(name, "counter-reset")) return error.Invalid;
        const id = try counterIdent(if (reversed) |r| std.mem.trim(u8, r, css_space) else token);
        if (reversed != null) try out.add("reversed(");
        try out.add(id.slice());
        if (reversed != null) try out.add(")");
        const next = try counterToken(&remaining);
        if (next != null and counterNumber(next.?)) {
            const amount = try integer(next.?, false);
            try out.add(" ");
            if (ctx) |c| {
                const n = try numeric(amount.slice(), c);
                // CSS rounds half an integer toward positive infinity.
                try out.num(std.math.clamp(@floor(n + 0.5), -2147483648, 2147483647));
            } else try out.add(amount.slice());
            token = (try counterToken(&remaining)) orelse return out;
        } else {
            if (reversed == null) try out.add(if (same(name, "counter-increment")) " 1" else " 0");
            token = next orelse return out;
        }
    }
    return error.Unsupported;
}
fn cssAngleExpression(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (try calcWithUnits(raw, .angle)) |e| {
        if (e.tag != .angle) return error.Invalid;
        if (ctx) |c| {
            var out: Serial = .{};
            const n = try angleQuantity(e, c);
            if (!std.math.isFinite(n) and !std.math.isNan(n)) return error.Unsupported;
            if (e.nonlinear or std.math.isNan(n)) try propertyFloat(&out, if (std.math.isNan(n)) 0 else n) else try out.num(n);
            try out.add("deg");
            return out;
        }
        var out: Serial = .{};
        try e.emit(&out, true);
        return out;
    }
    const a = cssAngle(raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    var out: Serial = .{};
    try out.num(if (ctx != null) angleDegrees(a) else a.scalar);
    try out.add(if (ctx != null) "deg" else a.unit);
    return out;
}
fn angleDegrees(a: TransformAngle) f64 {
    const ratio: f64 = if (same(a.unit, "deg")) 1 else if (same(a.unit, "grad")) 0.9 else if (same(a.unit, "turn")) 360 else 180.0 / std.math.pi;
    return a.scalar * ratio;
}
fn angleQuantity(e: Expr, ctx: LengthContext) Fault!f64 {
    return angleQuantityDepth(e, ctx, 0);
}
fn angleQuantityDepth(e: Expr, ctx: LengthContext, depth: u8) Fault!f64 {
    if (depth > 6) return error.Unsupported;
    if (e.tag != .angle) return error.Invalid;
    var n = e.coeff[@backingInt(Unit.deg)];
    for (e.symbols[0..e.symbol_count]) |term| {
        if (term.unit != .deg) return error.Unsupported;
        n += term.coefficient * try resolveSymbol(term, ctx, null, depth + 1);
    }
    return n;
}
fn specifiedFontStyle(tokens: []const []const u8) Fault!Serial {
    if (tokens.len == 1) return one(word(tokens[0], "normal italic oblique") orelse return error.Invalid);
    if (tokens.len != 2 or !same(tokens[0], "oblique")) return error.Invalid;
    if (cssAngle(tokens[1])) |a| {
        const degrees = angleDegrees(a);
        if (degrees < -90 or degrees > 90) return error.Invalid;
        if (degrees == 0) return one("normal");
    }
    var out = try one("oblique ");
    const angle = try cssAngleExpression(tokens[1], null);
    try out.add(angle.slice());
    return out;
}
fn offsetRotate(tokens: []const []const u8, ctx: ?LengthContext) Fault!Serial {
    if (tokens.len > 2) return error.Invalid;
    var keyword: ?[]const u8 = null;
    var angle: ?Serial = null;
    for (tokens) |t| {
        if (word(t, "auto reverse")) |k| {
            if (keyword != null) return error.Invalid;
            keyword = k;
        } else {
            if (angle != null) return error.Invalid;
            angle = try cssAngleExpression(t, ctx);
        }
    }
    if (ctx != null and keyword != null) {
        const base: f64 = if (same(keyword.?, "reverse")) 180 else 0;
        const addition = if (angle) |a| (cssAngle(a.slice()) orelse return error.Unsupported).scalar else 0;
        if (base + addition == 0) return one("auto");
        var out = try one("auto ");
        try out.num(base + addition);
        try out.add("deg");
        return out;
    }
    var out = if (keyword) |k| try one(k) else Serial{};
    if (angle) |a| try joinPosition(&out, a);
    return out;
}
pub fn computedBasicShape(name: []const u8, raw: []const u8, ctx: LengthContext) Fault!Serial {
    return shapePropertyAt(.{ .name = name, .kind = .basic_shape }, raw, ctx);
}
pub fn computedMotion(name: []const u8, raw: []const u8, ctx: LengthContext) Fault!Serial {
    if (same(name, "offset-path")) return motionPath(raw, ctx);
    if (same(name, "offset-distance")) return resolveLength(raw, ctx, false, null);
    if (same(name, "offset-anchor") or same(name, "offset-position")) {
        if (word(raw, if (same(name, "offset-anchor")) "auto" else "auto normal")) |key| return one(key);
        return computedObjectPosition(raw, ctx);
    }
    if (same(name, "offset-rotate")) {
        var parts: [8][]const u8 = undefined;
        const n = try tokenList(raw, &parts);
        return offsetRotate(parts[0..n], ctx);
    }
    return error.Unsupported;
}
fn trackTokenEnd(raw: []const u8) Fault!usize {
    var depth: u8 = 0;
    for (raw, 0..) |ch, i| {
        if (depth == 0 and (std.ascii.isWhitespace(ch) or ch == '[' or ch == '"' or ch == '\'' or std.mem.startsWith(u8, raw[i..], "/*"))) return i;
        if (ch == '(') {
            if (depth == 8) return error.Unsupported;
            depth += 1;
        } else if (ch == ')') {
            if (depth == 0) return error.Invalid;
            depth -= 1;
        }
    }
    if (depth != 0) return error.Invalid;
    return raw.len;
}
fn flushLineNames(out: *Serial, pending: *Serial) Fault!void {
    if (pending.len == 0) return;
    if (out.len != 0) try out.add(" ");
    try out.add("[");
    try out.add(pending.slice());
    try out.add("]");
    pending.len = 0;
}
const TemplateAreaParts = struct { value: Serial, rows: Serial, areas: Serial };
fn flushTemplateNames(canonical: *Serial, tracks: *Serial, pending: *Serial, comptime collect_parts: bool) Fault!void {
    if (collect_parts) {
        var copy = pending.*;
        try flushLineNames(tracks, &copy);
    }
    try flushLineNames(canonical, pending);
}
fn templateAreaRows(input: []const u8, comptime collect_parts: bool) Fault!TemplateAreaParts {
    var raw = try trackSkip(input);
    var canonical: Serial = .{};
    var tracks: Serial = .{};
    var all_areas: Serial = .{};
    var pending: Serial = .{};
    var raw_groups: u8 = 0;
    var saw_names = false;
    var saw_row = false;
    var can_size = false;
    for (0..80) |_| {
        if (raw.len == 0) {
            if (!saw_row or raw_groups > 1) return error.Invalid;
            if (collect_parts and can_size) try joinPosition(&tracks, try one("auto"));
            try flushTemplateNames(&canonical, &tracks, &pending, collect_parts);
            const areas = try templateAreas(all_areas.slice()); // Check equal widths and rectangular named areas.
            return .{ .value = canonical, .rows = tracks, .areas = areas };
        }
        if (raw[0] == '[') {
            const end = std.mem.indexOfScalar(u8, raw, ']') orelse return error.Invalid;
            raw_groups += 1;
            if (!saw_row and raw_groups > 1) return error.Invalid;
            var validated: Serial = .{};
            try trackNames(&validated, raw[1..end], false);
            if (validated.len > 0) {
                if (pending.len != 0) try pending.add(" ");
                try pending.add(validated.slice()[1 .. validated.len - 1]);
                saw_names = true;
            }
            raw = try trackSkip(raw[end + 1 ..]);
        } else if (raw[0] == '"' or raw[0] == '\'') {
            if (collect_parts and can_size) try joinPosition(&tracks, try one("auto"));
            try flushTemplateNames(&canonical, &tracks, &pending, collect_parts);
            raw_groups = 0;
            saw_names = false;
            var consumed: usize = 0;
            _ = try decodeQuoted(raw, &consumed);
            const area = try templateAreas(raw[0..consumed]);
            try joinPosition(&canonical, area);
            try joinPosition(&all_areas, area);
            raw = try trackSkip(raw[consumed..]);
            saw_row = true;
            can_size = true;
        } else {
            if (!can_size or saw_names) return error.Invalid;
            const end = try trackTokenEnd(raw);
            if (end == 0) return error.Invalid;
            const t = try trackSize(raw[0..end], null);
            if (!same(t.value.slice(), "auto")) try joinPosition(&canonical, t.value);
            if (collect_parts) try joinPosition(&tracks, t.value);
            raw = try trackSkip(raw[end..]);
            can_size = false;
        }
    }
    return error.Unsupported;
}
fn isAutoFlow(raw: []const u8) bool {
    var tokens: Tokens = .{ .raw = raw };
    const first = (tokens.next() catch return false) orelse return false;
    if (same(first, "auto-flow")) return true;
    if (!same(first, "dense")) return false;
    return same((tokens.next() catch return false) orelse return false, "auto-flow");
}
const ImplicitFlowParts = struct { value: Serial, tracks: Serial, dense: bool };
fn implicitFlow(raw: []const u8) Fault!ImplicitFlowParts {
    var tokens: Tokens = .{ .raw = raw };
    const first = (tokens.next() catch return error.Unsupported) orelse return error.Invalid;
    var dense = same(first, "dense");
    if (dense) {
        if (!same((tokens.next() catch return error.Unsupported) orelse return error.Invalid, "auto-flow")) return error.Invalid;
    } else if (!same(first, "auto-flow")) return error.Invalid else {
        const save = tokens.index;
        if (same((tokens.next() catch return error.Unsupported) orelse "", "dense")) {
            dense = true;
        } else tokens.index = save;
    }
    var out = try one(if (dense) "auto-flow dense" else "auto-flow");
    const remaining = try trackSkip(raw[tokens.index..]);
    var tracks = try one("auto");
    if (remaining.len != 0) {
        const v = trackList(remaining, null, false, false) catch |e| {
            if (e == error.Unsupported and simpleUnknownTrackFunction(remaining)) return error.Invalid;
            return e;
        };
        tracks = v.value;
        if (!same(tracks.slice(), "auto")) try joinPosition(&out, tracks);
    }
    return .{ .value = out, .tracks = tracks, .dense = dense };
}
fn simpleUnknownTrackFunction(raw: []const u8) bool {
    const p = std.mem.indexOfScalar(u8, raw, '(') orelse return false;
    return nameWord(raw[0..p]) and word(raw[0..p], "calc min max clamp fit-content minmax repeat var env if sibling-count sibling-index anchor-size random") == null and
        std.mem.endsWith(u8, raw, "()");
}
const TemplateValue = struct { value: Serial, components: [6]Serial };
fn gridTemplateValue(name: []const u8, input: []const u8, comptime collect_parts: bool) Fault!TemplateValue {
    const raw = try trackSkip(input);
    var fields: [6]Serial = .{ try one("none"), try one("none"), try one("none"), try one("auto"), try one("auto"), try one("row") };
    if (word(std.mem.trimEnd(u8, raw, css_space), common_keywords ++ " none")) |value| {
        const canonical = try one(value);
        if (!same(value, "none")) @memset(&fields, canonical);
        return .{ .value = canonical, .components = fields };
    }
    const slash = shapeDelimiter(raw, '/');
    const left = std.mem.trim(u8, if (slash) |at| raw[0..at] else raw, css_space);
    const right = if (slash) |at| std.mem.trim(u8, raw[at + 1 ..], css_space) else "";
    const has_areas = std.mem.indexOfAny(u8, left, "\"'") != null;
    if (std.mem.indexOfAny(u8, right, "\"'") != null) return error.Invalid;
    if (has_areas) {
        const parsed = try templateAreaRows(left, collect_parts);
        var canonical = parsed.value;
        fields[0] = parsed.rows;
        fields[2] = parsed.areas;
        if (slash != null) {
            if (same(right, "none") or right.len == 0) return error.Invalid;
            const v = try trackList(right, null, true, true); // explicit list, no repeat in the areas shorthand
            fields[1] = v.value;
            try canonical.add(" / ");
            try canonical.add(v.value.slice());
        }
        return .{ .value = canonical, .components = fields };
    }
    if (slash == null or left.len == 0 or right.len == 0) return error.Invalid;
    const lf = isAutoFlow(left);
    const rf = isAutoFlow(right);
    if ((lf or rf) and (!same(name, "grid") or (lf and rf))) return error.Invalid;
    const lhs = if (lf) v: {
        const flow = try implicitFlow(left);
        fields[3] = flow.tracks;
        fields[5] = try one(if (flow.dense) "dense" else "row");
        break :v flow.value;
    } else v: {
        fields[0] = try gridTrackValue("grid-template-rows", left, null);
        break :v fields[0];
    };
    const rhs = if (rf) v: {
        const flow = try implicitFlow(right);
        fields[4] = flow.tracks;
        fields[5] = try one(if (flow.dense) "column dense" else "column");
        break :v flow.value;
    } else v: {
        fields[1] = try gridTrackValue("grid-template-columns", right, null);
        break :v fields[1];
    };
    var canonical = lhs;
    if (!same(lhs.slice(), "none") or !same(rhs.slice(), "none")) {
        try canonical.add(" / ");
        try canonical.add(rhs.slice());
    }
    return .{ .value = canonical, .components = fields };
}
fn templateValue(name: []const u8, input: []const u8) Fault!Serial {
    return (try gridTemplateValue(name, input, false)).value;
}
/// Native structured declaration expansion. Grid-template selects rows,
/// columns and areas; grid additionally selects both auto tracks and flow.
pub fn gridTemplateComponents(name: []const u8, input: []const u8) Fault![6]Serial {
    if (word(name, "grid grid-template") == null) return error.Unsupported;
    return (try gridTemplateValue(name, input, true)).components;
}

fn gridAreaProjection(rows_raw: []const u8, cols: []const u8, areas_raw: []const u8) Fault!?Serial {
    var rows = try trackSkip(rows_raw);
    var areas = try trackSkip(areas_raw);
    var out: Serial = .{};
    var count: usize = 0;
    while (areas.len != 0) {
        if (count == 80 or (areas[0] != '"' and areas[0] != '\'')) return null;
        count += 1;
        if (rows.len > 0 and rows[0] == '[') {
            const end = std.mem.indexOfScalar(u8, rows, ']') orelse return null;
            try joinPosition(&out, try one(rows[0 .. end + 1]));
            rows = try trackSkip(rows[end + 1 ..]);
        }
        if (rows.len == 0) return null;
        const track_end = try trackTokenEnd(rows);
        if (track_end == 0 or trackFunction(rows[0..track_end], "repeat") != null or
            word(rows[0..track_end], "none subgrid") != null) return null;
        var consumed: usize = 0;
        _ = try decodeQuoted(areas, &consumed);
        try joinPosition(&out, try one(areas[0..consumed]));
        if (!same(rows[0..track_end], "auto")) try joinPosition(&out, try one(rows[0..track_end]));
        areas = try trackSkip(areas[consumed..]);
        rows = try trackSkip(rows[track_end..]);
    }
    if (count == 0) return null;
    if (rows.len > 0 and rows[0] == '[') {
        const end = std.mem.indexOfScalar(u8, rows, ']') orelse return null;
        try joinPosition(&out, try one(rows[0 .. end + 1]));
        rows = try trackSkip(rows[end + 1 ..]);
    }
    if (rows.len != 0) return null;
    if (!same(cols, "none")) {
        _ = trackList(cols, null, true, true) catch return null;
        try out.add(" / ");
        try out.add(cols);
    }
    return out;
}

pub fn gridTemplateFromComponents(name: []const u8, parts: []const []const u8) Fault!?Serial {
    const full = same(name, "grid");
    if (parts.len != (if (full) @as(usize, 6) else 3)) return error.Unsupported;
    const template_simple = !full or (same(parts[3], "auto") and same(parts[4], "auto") and same(parts[5], "row"));
    if (template_simple) {
        if (!same(parts[2], "none")) return gridAreaProjection(parts[0], parts[1], parts[2]);
        var out = try one(parts[0]);
        if (!same(parts[0], "none") or !same(parts[1], "none")) {
            try out.add(" / ");
            try out.add(parts[1]);
        }
        return out;
    }
    if (!same(parts[2], "none")) return null;
    const flow = parts[5];
    const dense = same(flow, "dense") or same(flow, "column dense");
    const row = word(flow, "row dense") != null;
    const column = same(flow, "column") or same(flow, "column dense");
    if (!row and !column) return null;
    if (row and (!same(parts[0], "none") or !same(parts[4], "auto"))) return null;
    if (column and (!same(parts[1], "none") or !same(parts[3], "auto"))) return null;
    var auto_flow = try one(if (dense) "auto-flow dense" else "auto-flow");
    const auto_track = parts[if (row) @as(usize, 3) else 4];
    if (!same(auto_track, "auto")) try joinPosition(&auto_flow, try one(auto_track));
    var out = if (row) auto_flow else try one(parts[0]);
    try out.add(" / ");
    try out.add(if (row) parts[1] else auto_flow.slice());
    return out;
}

fn rayValue(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const body = trackFunction(raw, "ray") orelse return error.Invalid;
    const p = try ShapeParts.read(body);
    const t = p.slice();
    var angle: ?Serial = null;
    var position: ?Serial = null;
    var size: ?[]const u8 = null;
    var contain_ray = false;
    var i: usize = 0;
    const sizes = "closest-side closest-corner farthest-side farthest-corner sides";
    while (i < t.len) : (i += 1) {
        if (word(t[i], sizes)) |s| {
            if (size != null) return error.Invalid;
            size = s;
        } else if (same(t[i], "contain")) {
            if (contain_ray) return error.Invalid;
            contain_ray = true;
        } else if (same(t[i], "at")) {
            if (position != null) return error.Invalid;
            const start = i + 1;
            var end = start;
            while (end < t.len) : (end += 1) {
                if (word(t[end], sizes ++ " at contain") != null or cssAngle(t[end]) != null or (trackFunction(t[end], "calc") != null and (calcWithUnits(t[end], .angle) catch null) != null)) break;
            }
            if (end == start) return error.Invalid;
            var pos: Serial = .{};
            try shapePosition(&pos, t[start..end]);
            position = if (ctx) |c| try computedObjectPosition(pos.slice(), c) else pos;
            i = end - 1;
        } else {
            if (angle != null) return error.Invalid;
            angle = try cssAngleExpression(t[i], ctx);
        }
    }
    var out = try one("ray(");
    try out.add((angle orelse return error.Invalid).slice());
    if (size) |s| if (!same(s, "closest-side")) {
        try out.add(" ");
        try out.add(s);
    };
    if (contain_ray) try out.add(" contain");
    if (position) |p_value| {
        try out.add(" at ");
        try out.add(p_value.slice());
    }
    try out.add(")");
    return out;
}
fn motionPathComponent(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (word(raw, "none border-box padding-box content-box fill-box stroke-box view-box")) |key| return one(key);
    if (trackFunction(raw, "ray") != null) return rayValue(raw, ctx);
    if (trackFunction(raw, "path")) |body| if (shapeDelimiter(body, ',') != null) return error.Invalid;
    if (ctx != null) return shapeFunctionAt(raw, ctx);
    return shapeFunction(raw);
}
fn motionPath(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const p = try ShapeParts.read(raw);
    const t = p.slice();
    if (t.len == 0 or t.len > 2) return error.Invalid;
    if (t.len == 1) if (word(t[0], common_keywords)) |key| return one(key);
    var shape: ?Serial = null;
    var box: ?[]const u8 = null;
    for (t) |v| {
        if (word(v, "border-box padding-box content-box fill-box stroke-box view-box")) |key| {
            if (box != null) return error.Invalid;
            box = key;
        } else {
            if (shape != null) return error.Invalid;
            shape = try motionPathComponent(v, ctx);
        }
    }
    if (shape) |value| {
        var out = value;
        if (box) |k| {
            if (same(out.slice(), "none")) return error.Invalid;
            if (!same(k, "border-box")) try joinPosition(&out, try one(k));
        }
        return out;
    }
    return one(box orelse return error.Invalid);
}
fn pathStart(raw: []const u8) bool {
    if (word(raw, "none border-box padding-box content-box fill-box stroke-box view-box") != null) return true;
    const p = std.mem.indexOfScalar(u8, raw, '(') orelse return false;
    return word(raw[0..p], "path ray circle ellipse inset polygon shape rect xywh url") != null;
}
pub const offset_longhands = [_][]const u8{ "offset-position", "offset-path", "offset-distance", "offset-rotate", "offset-anchor" };

pub fn offsetComponents(raw: []const u8) Fault![5]Serial {
    const slash = shapeDelimiter(raw, '/');
    const before = if (slash) |i| raw[0..i] else raw;
    const anchor = if (slash) |i| try graphicPosition("offset-anchor", raw[i + 1 ..]) else try one("auto");
    const p = try ShapeParts.read(before);
    const t = p.slice();
    if (t.len == 0) return error.Invalid;
    var path_index: ?usize = null;
    for (t, 0..) |v, i| if (pathStart(v)) {
        path_index = i;
        break;
    };
    if (path_index == null) {
        return .{ try graphicPosition("offset-position", before), try one("none"), try one("0px"), try one("auto"), anchor };
    }
    const start = path_index.?;
    var after = start + 1;
    if (after < t.len and word(t[after], "border-box padding-box content-box fill-box stroke-box view-box") != null) after += 1;
    const path = try motionPath(before[@intFromPtr(t[start].ptr) - @intFromPtr(before.ptr) .. @intFromPtr(t[after - 1].ptr) - @intFromPtr(before.ptr) + t[after - 1].len], null);
    const position = if (start == 0) try one("normal") else try graphicPosition("offset-position", before[0 .. @intFromPtr(t[start].ptr) - @intFromPtr(before.ptr)]);
    var dist: ?Serial = null;
    var direction: [2][]const u8 = undefined;
    var count: usize = 0;
    var seen_separator_after_angle = false;
    for (t[after..]) |part| {
        const angle_calc: ?Expr = calcWithUnits(part, .angle) catch null;
        const could_rotate = word(part, "auto reverse") != null or cssAngle(part) != null or
            (angle_calc != null and angle_calc.?.tag == .angle);
        if (could_rotate) {
            if (count == direction.len or seen_separator_after_angle) return error.Invalid;
            direction[count] = part;
            count += 1;
        } else {
            if (dist != null) return error.Invalid;
            dist = try length(part, true, "");
            if (count > 0) seen_separator_after_angle = true;
        }
    }
    const rotation = if (count != 0) try offsetRotate(direction[0..count], null) else try one("auto");
    return .{ position, path, dist orelse try one("0px"), rotation, anchor };
}

fn emitOffset(parts: [5]Serial) Fault!Serial {
    const position, const path, const dist, const rotation, const anchor = parts;
    var out: Serial = .{};
    const has_path = !same(path.slice(), "none");
    var default_rotation = same(rotation.slice(), "auto");
    if (std.mem.startsWith(u8, rotation.slice(), "auto ")) if (cssAngle(rotation.slice()[5..])) |angle| {
        default_rotation = angle.scalar == 0;
    };
    const has_motion = has_path or !same(dist.slice(), "0px") or !default_rotation;
    if (!same(position.slice(), "normal") or !has_motion) try joinPosition(&out, position);
    if (has_motion) {
        try joinPosition(&out, path);
        if (!same(dist.slice(), "0px")) try joinPosition(&out, dist);
        if (!default_rotation) try joinPosition(&out, rotation);
    }
    if (!same(anchor.slice(), "auto")) {
        try out.add(" / ");
        try out.add(anchor.slice());
    }
    return out;
}

pub fn offsetFromComponents(parts: [5]Serial) Fault!?Serial {
    const serial = try emitOffset(parts);
    const reparsed = offsetComponents(serial.slice()) catch return null;
    for (reparsed, parts) |a, b| if (!sameSerial(a, b)) return null;
    return serial;
}
fn offsetShorthand(raw: []const u8) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords)) |wide| return one(wide);
    return emitOffset(try offsetComponents(raw));
}
// CSS Animations 2 / Transitions 2 list shorthands. Longhand state and
// paint timeline are separate; this stage serializes complete item tuples.
const AnimationItem = struct {
    duration: ?Serial = null,
    easing: ?Serial = null,
    delay: ?Serial = null,
    count: ?Serial = null,
    direction: ?[]const u8 = null,
    fill: ?[]const u8 = null,
    play: ?[]const u8 = null,
    name: ?[]const u8 = null,
    behavior: ?[]const u8 = null,
};
const animation_directions = "normal reverse alternate alternate-reverse";
const animation_fill = "none backwards forwards both";
const animation_play = "running paused";
const easing_names = "linear ease ease-in ease-out ease-in-out step-start step-end";
fn timeToken(t: []const u8) Fault!bool {
    if (try calcWithUnits(t, .time)) |e| return e.tag == .time;
    var end = t.len;
    while (end > 0 and std.ascii.isAlphabetic(t[end - 1])) end -= 1;
    return word(t[end..], "s ms") != null and number(t[0..end]) != null;
}
fn easingToken(t: []const u8) bool {
    if (word(t, easing_names) != null) return true;
    return trackFunction(t, "linear") != null or trackFunction(t, "cubic-bezier") != null or trackFunction(t, "steps") != null;
}
fn nameCollision(t: []const u8, animation: bool) bool {
    return word(t, if (animation) animation_directions ++ " " ++ animation_fill ++ " " ++ animation_play ++ " infinite auto " ++ easing_names else "normal allow-discrete " ++ easing_names) != null;
}
fn nonzeroTime(value: Serial) bool {
    return !same(value.slice(), "0s") and !same(value.slice(), "0ms") and !same(value.slice(), "auto");
}
fn parseTimelineItem(raw: []const u8, animation: bool) Fault!AnimationItem {
    var parts = try ShapeParts.read(raw);
    const tokens = parts.slice();
    if (tokens.len == 0) return error.Invalid;
    var item: AnimationItem = .{};
    for (tokens) |token| {
        if (word(token, common_keywords ++ " default") != null) return error.Invalid;
        const temporal = timeToken(token) catch |err| switch (err) {
            error.Invalid => false,
            error.Unsupported => return error.Unsupported,
        };
        if (temporal) {
            if (item.duration == null) {
                item.duration = try timeValue(token, if (animation) "animation-duration" else "transition-duration", false);
            } else if (item.delay == null) {
                item.delay = try timeValue(token, if (animation) "animation-delay" else "transition-delay", false);
            } else return error.Invalid;
            continue;
        }
        if (easingToken(token) and item.easing == null) {
            var easing: Serial = .{};
            try easingPart(token, &easing, null);
            item.easing = easing;
            continue;
        }
        if (animation) {
            if (same(token, "auto") and item.duration == null) {
                item.duration = try one("auto");
                continue;
            }
            if ((number(token) != null or same(token, "infinite")) and item.count == null) {
                item.count = try singleScalar(token, .{ .name = "animation-iteration-count", .kind = .scalar_list, .words = "infinite" });
                continue;
            }
            if (item.direction == null) if (word(token, animation_directions)) |key| {
                item.direction = key;
                continue;
            };
            if (item.fill == null) if (word(token, animation_fill)) |key| {
                item.fill = key;
                continue;
            };
            if (item.play == null) if (word(token, animation_play)) |key| {
                item.play = key;
                continue;
            };
        } else if (item.behavior == null) if (word(token, "normal allow-discrete")) |key| {
            item.behavior = key;
            continue;
        };
        if (item.name != null) return error.Invalid;
        if (deferred(token) and !easingToken(token)) return error.Unsupported;
        if (token[0] == '"' or token[0] == '\'') return error.Unsupported;
        if (!nameWord(token)) return error.Invalid;
        item.name = token;
    }
    if (item.name) |name| if (nameCollision(name, animation)) return error.Unsupported;
    return item;
}

fn showTimelineItem(item: AnimationItem, animation: bool) Fault!Serial {
    var out: Serial = .{};
    if (!animation) if (item.name) |key| if (!same(key, "all")) try joinPosition(&out, try one(key));
    const emit_delay = if (item.delay) |value| nonzeroTime(value) else false;
    if (item.duration) |value| if (nonzeroTime(value) or emit_delay) try joinPosition(&out, value);
    if (item.easing) |value| if (!same(value.slice(), "ease")) try joinPosition(&out, value);
    if (emit_delay) try joinPosition(&out, item.delay.?);
    if (animation) {
        if (item.count) |value| if (!same(value.slice(), "1")) try joinPosition(&out, value);
        if (item.direction) |key| if (!same(key, "normal")) try joinPosition(&out, try one(key));
        if (item.fill) |key| if (!same(key, "none")) try joinPosition(&out, try one(key));
        if (item.play) |key| if (!same(key, "running")) try joinPosition(&out, try one(key));
        if (item.name) |key| try joinPosition(&out, try one(key));
    } else if (item.behavior) |key| if (!same(key, "normal")) try joinPosition(&out, try one(key));
    if (out.len == 0) return one(if (animation) "none" else "all");
    return out;
}
fn timelineShorthand(name: []const u8, raw: []const u8) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords)) |wide| return one(wide);
    var list: CssList = .{ .rest = raw };
    var out: Serial = .{};
    for (0..16) |i| {
        const t = (try list.next()) orelse return out;
        if (i != 0) try out.add(", ");
        const animation = same(name, "animation");
        const value = try showTimelineItem(try parseTimelineItem(t, animation), animation);
        try out.add(value.slice());
    }
    return if (list.exhausted) out else error.Unsupported;
}
pub const animation_longhands = [_][]const u8{
    "animation-duration",  "animation-timing-function", "animation-delay",      "animation-iteration-count",
    "animation-direction", "animation-fill-mode",       "animation-play-state", "animation-name",
    "animation-timeline",  "animation-range-start",     "animation-range-end",
};
pub const transition_longhands = [_][]const u8{
    "transition-property", "transition-duration", "transition-timing-function", "transition-delay", "transition-behavior",
};

fn listAppend(out: *Serial, text: []const u8) Fault!void {
    if (out.len != 0) try out.add(", ");
    try out.add(text);
}

/// Animation/transition state is transposed from item tuples to longhand
/// lists. Reset-only animation fields are single values even for many items.
pub fn timelineComponents(name: []const u8, raw: []const u8) Fault![11]Serial {
    const animation = same(name, "animation");
    var result: [11]Serial = @splat(.{});
    var list: CssList = .{ .rest = raw };
    var count: usize = 0;
    while (try list.next()) |t| {
        if (count == 16) return error.Unsupported;
        count += 1;
        const item = try parseTimelineItem(t, animation);
        const duration = item.duration orelse try one(if (animation) "auto" else "0s");
        const easing = item.easing orelse try one("ease");
        const delay = item.delay orelse try one("0s");
        if (animation) {
            const repetitions = item.count orelse try one("1");
            for ([_][]const u8{
                duration.slice(),        easing.slice(),             delay.slice(),           repetitions.slice(), item.direction orelse "normal",
                item.fill orelse "none", item.play orelse "running", item.name orelse "none",
            }, 0..) |value, i| try listAppend(&result[i], value);
        } else {
            for ([_][]const u8{ item.name orelse "all", duration.slice(), easing.slice(), delay.slice(), item.behavior orelse "normal" }, 0..) |value, i| {
                try listAppend(&result[i], value);
            }
        }
    }
    if (animation) {
        result[8] = try one("auto");
        result[9] = try one("normal");
        result[10] = try one("normal");
    }
    return result;
}

/// Serialize a shorthand only if it faithfully represents every stored
/// longhand list. Nonuniform lists or reset-only overrides stay longhands.
pub fn timelineFromComponents(name: []const u8, values: []const []const u8) Fault!?Serial {
    const animation = same(name, "animation");
    const n: usize = if (animation) 8 else 5;
    if (values.len != (if (animation) @as(usize, 11) else 5)) return error.Invalid;
    if (animation and (!same(values[8], "auto") or !same(values[9], "normal") or !same(values[10], "normal"))) return null;
    var lists: [8]CssList = undefined;
    for (values[0..n], 0..) |item, i| lists[i] = .{ .rest = item };
    var result: Serial = .{};
    for (0..16) |_| {
        var pieces: [8][]const u8 = undefined;
        var seen: usize = 0;
        for (lists[0..n], 0..) |*list, i| {
            if (try list.next()) |piece| {
                pieces[i] = piece;
                seen += 1;
            }
        }
        if (seen == 0) break;
        if (seen != n) return null;
        const item: AnimationItem = if (animation) .{
            .duration = try one(pieces[0]),
            .easing = try one(pieces[1]),
            .delay = try one(pieces[2]),
            .count = try one(pieces[3]),
            .direction = pieces[4],
            .fill = pieces[5],
            .play = pieces[6],
            .name = pieces[7],
        } else .{
            .name = pieces[0],
            .duration = try one(pieces[1]),
            .easing = try one(pieces[2]),
            .delay = try one(pieces[3]),
            .behavior = pieces[4],
        };
        const shown = try showTimelineItem(item, animation);
        try listAppend(&result, shown.slice());
    }
    for (lists[0..n]) |list| if (!list.exhausted) return null;
    const roundtrip = timelineComponents(name, result.slice()) catch return null;
    for (values, 0..) |raw, i| if (!std.mem.eql(u8, raw, roundtrip[i].slice())) return null;
    return result;
}

fn animationTimelineValue(raw: []const u8) Fault!Serial {
    const text = std.mem.trim(u8, raw, css_space);
    if (word(text, common_keywords)) |wide| return one(wide);
    var list: CssList = .{ .rest = text };
    var out: Serial = .{};
    while (try list.next()) |part| {
        if (word(part, "auto none")) |k| {
            try listAppend(&out, k);
        } else if (std.mem.startsWith(u8, part, "--")) {
            const id = try counterIdent(part);
            try listAppend(&out, id.slice());
        } else if (deferred(part)) return error.Unsupported else return error.Invalid;
    }
    return out;
}

fn areaKeyword(t: []const u8) Fault![]const u8 {
    if (word(t, "left right top bottom center start end span-left span-right span-top span-bottom span-all")) |k| return k;
    const logical = "span-start span-end self-start self-end span-self-start span-self-end " ++
        "x-start x-end y-start y-end self-x-start self-x-end self-y-start self-y-end " ++
        "span-x-start span-x-end span-y-start span-y-end span-self-x-start span-self-x-end span-self-y-start span-self-y-end " ++
        "block-start block-end inline-start inline-end self-block-start self-block-end self-inline-start self-inline-end " ++
        "span-block-start span-block-end span-inline-start span-inline-end span-self-block-start span-self-block-end span-self-inline-start span-self-inline-end";
    return if (word(t, logical) != null) error.Unsupported else error.Invalid;
}
fn positionArea(t: []const []const u8) Fault!Serial {
    if (t.len == 0 or t.len > 2) return error.Invalid;
    const a = try areaKeyword(t[0]);
    if (t.len == 1) return one(a);
    const b = try areaKeyword(t[1]);
    const a_x = word(a, "left right span-left span-right") != null;
    const a_y = word(a, "top bottom span-top span-bottom") != null;
    const b_x = word(b, "left right span-left span-right") != null;
    const b_y = word(b, "top bottom span-top span-bottom") != null;
    if (a_x and b_x or a_y and b_y) return error.Invalid;
    if (same(a, b)) return one(a);
    if ((!a_x and !a_y) or (!b_x and !b_y)) return error.Unsupported;
    var out = try one(if (a_y and b_x) b else a);
    try joinPosition(&out, try one(if (a_y and b_x) a else b));
    return out;
}
fn tryOption(raw: []const u8) Fault!Serial {
    var parts: [8][]const u8 = undefined;
    const tokens = parts[0..try tokenList(raw, &parts)];
    const tactics = [_][]const u8{ "flip-block", "flip-inline", "flip-start", "flip-x", "flip-y" };
    var bits: u8 = 0;
    var name: ?Serial = null;
    var list: Serial = .{};
    var dash_in_middle = false;
    var areas: usize = 0;
    for (tokens) |t| {
        for (tactics, 0..) |k, i| {
            if (!same(t, k)) continue;
            const bit: u8 = @as(u8, 1) << @intCast(i);
            if (bits & bit != 0 or dash_in_middle) return error.Invalid;
            bits |= bit;
            try joinPosition(&list, try one(k));
            break;
        } else {
            if (std.mem.startsWith(u8, t, "--") and t.len > 2) {
                if (name != null) return error.Invalid;
                name = try counterIdent(t);
                dash_in_middle = list.len != 0;
            } else {
                if (same(t, "none")) return error.Invalid;
                if (deferred(t)) return error.Unsupported;
                areas += 1;
            }
        }
    }
    if (areas != 0) {
        if (bits != 0 or name != null) return error.Invalid;
        return positionArea(tokens);
    }
    var out = name orelse return list;
    if (list.len != 0) try joinPosition(&out, list);
    return out;
}
pub fn positionTryValue(name: []const u8, raw: []const u8) Fault!Serial {
    const input = std.mem.trim(u8, raw, css_space);
    if (word(input, common_keywords ++ " none")) |key| return one(key);
    var order: ?[]const u8 = null;
    var options = input;
    if (same(name, "position-try")) {
        var t: Tokens = .{ .raw = input };
        const token = (t.next() catch return error.Unsupported) orelse return error.Invalid;
        order = word(token, "normal most-width most-height most-block-size most-inline-size");
        if (order != null) options = std.mem.trim(u8, input[t.index..], css_space);
    }
    var out: Serial = .{};
    if (order) |k| if (!same(k, "normal")) try out.add(k);
    if (same(options, "none")) {
        try joinPosition(&out, try one("none"));
        return out;
    }
    var list: CssList = .{ .rest = options };
    for (0..16) |i| {
        const option = (try list.next()) orelse return out;
        const value = try tryOption(option);
        if (i != 0) {
            try out.add(", ");
            try out.add(value.slice());
        } else try joinPosition(&out, value);
    }
    return if (list.exhausted) out else error.Unsupported;
}

const RangeWeights = [3]f128;
const range_levels = [_][]const u8{ "standard", "constrained", "no-limit" };
const RangeMix = struct { vector: RangeWeights = @splat(0), serial: Serial = .{}, known: bool = true };
fn rangeMix(raw: []const u8, ctx: ?LengthContext, depth: usize) Fault!RangeMix {
    if (depth == 6) return error.Unsupported;
    for (range_levels, 0..) |level, i| if (same(raw, level)) {
        var res: RangeMix = .{ .serial = try one(level) };
        res.vector[i] = 1;
        return res;
    };
    const args = trackFunction(raw, "dynamic-range-limit-mix") orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    var list: CssList = .{ .rest = args };
    var res: RangeMix = .{ .serial = try one("dynamic-range-limit-mix(") };
    var weight_total: f128 = 0;
    var count: usize = 0;
    while (try list.next()) |item| {
        if (count == 16) return error.Unsupported;
        var slots: [8][]const u8 = undefined;
        const n = try tokenList(item, &slots);
        if (n != 2) return error.Invalid;
        const child = try rangeMix(slots[0], ctx, depth + 1);
        const e = (try calc(slots[1])) orelse atom(slots[1]) orelse return error.Invalid;
        if (!e.had_percent or hasLengthUnit(e)) return error.Invalid;
        const value = if (ctx) |c| weight: {
            const resolved = try resolveExpr(e, c, null, 0);
            if (resolved.px != 0 or resolved.percent == null) return error.Invalid;
            break :weight std.math.clamp(resolved.percent.?, 0, 100);
        } else if (e.symbol_count == 0) e.coeff[@backingInt(Unit.percent)] else null;
        const authored_calc = trackFunction(slots[1], "calc") != null;
        if (ctx == null and !authored_calc and value != null and (value.? < 0 or value.? > 100)) return error.Invalid;
        if (value) |v| {
            const weight: f128 = @floatCast(std.math.clamp(v, 0, 100));
            weight_total += weight;
            for (&res.vector, child.vector) |*parent, coef| parent.* += weight * coef;
        }
        res.known = res.known and child.known and value != null;
        if (ctx == null) {
            if (count != 0) try res.serial.add(", ");
            try res.serial.add(child.serial.slice());
            try res.serial.add(" ");
            try e.emit(&res.serial, authored_calc);
        }
        count += 1;
    }
    if (count < 2 or (res.known and weight_total == 0)) return error.Invalid;
    if (res.known) for (&res.vector) |*v| {
        v.* /= weight_total;
    };
    if (ctx == null) try res.serial.add(")");
    return res;
}
pub fn dynamicRangeLimit(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const input = std.mem.trim(u8, raw, css_space);
    if (word(input, common_keywords)) |key| return one(key);
    const r = try rangeMix(input, ctx, 0);
    if (ctx == null) return r.serial;
    if (!r.known) return error.Unsupported;
    var out: Serial = .{};
    var count: usize = 0;
    for (r.vector, range_levels) |v, level| {
        if (v == 0) continue;
        if (v == 1) return one(level);
        if (count == 0) try out.add("dynamic-range-limit-mix(") else try out.add(", ");
        try out.add(level);
        try out.add(" ");
        try out.num(@floatCast(v * 100));
        try out.add("%");
        count += 1;
    }
    if (count < 2) return error.Unsupported;
    try out.add(")");
    return out;
}

fn imageColor(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const color = @import("color_cssom.zig");
    return switch (if (ctx) |c| color.computed(raw, .{ .font_px = c.em }) else color.specified(raw)) {
        .valid => |v| one(v.slice()),
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
}
fn imageLength(t: []const u8, ctx: ?LengthContext, conic: bool) Fault!Serial {
    if (conic) {
        if (cssAngle(t) != null) return cssAngleExpression(t, ctx);
        if (try calcWithUnits(t, .angle_percent)) |e| {
            if (e.tag != .angle_percent) return error.Invalid;
            if (ctx != null and e.symbol_count != 0) return error.Unsupported;
            var out: Serial = .{};
            try e.emit(&out, ctx == null or e.count() > 1);
            return out;
        }
    }
    const v = if (ctx) |c| try resolveLength(t, c, false, null) else try length(t, true, "");
    if (conic and std.mem.indexOfScalar(u8, v.slice(), '%') == null) return error.Invalid;
    return v;
}
fn gradientPrelude(name: []const u8, t: []const []const u8, ctx: ?LengthContext) Fault!?Serial {
    if (t.len == 0) return error.Invalid;
    var out: Serial = .{};
    if (std.ascii.findIgnoreCase(name, "linear") != null) {
        if (same(t[0], "to")) {
            if (t.len < 2 or t.len > 3) return error.Invalid;
            out = try one("to");
            const first = word(t[1], "left right top bottom") orelse return error.Invalid;
            const axis = axisOf(first);
            try joinPosition(&out, try one(first));
            if (t.len == 3) {
                const second = word(t[2], "left right top bottom") orelse return error.Invalid;
                if (axis == axisOf(second)) return error.Invalid;
                try joinPosition(&out, try one(second));
            }
            return out;
        }
        if (t.len == 1 and (cssAngle(t[0]) != null or trackFunction(t[0], "calc") != null)) return try cssAngleExpression(t[0], ctx);
        return null;
    }
    var at: ?usize = null;
    for (t, 0..) |v, i| if (same(v, "at")) {
        at = i;
        break;
    };
    const end = at orelse t.len;
    const prefix = t[0..end];
    const conic = std.ascii.findIgnoreCase(name, "conic") != null;
    if (conic) {
        if (prefix.len != 0) {
            if (!same(prefix[0], "from")) return if (at == null) null else error.Invalid;
            if (prefix.len != 2) return error.Invalid;
            const angle = try cssAngleExpression(prefix[1], ctx);
            if (!same(angle.slice(), "0deg")) {
                try out.add("from ");
                try out.add(angle.slice());
            }
        }
    } else if (prefix.len != 0) {
        const explicit_shape = word(prefix[0], "circle ellipse");
        const size_keywords = "closest-side farthest-side closest-corner farthest-corner";
        const size_offset: usize = if (explicit_shape == null) 0 else 1;
        if (explicit_shape == null and at == null and word(prefix[0], size_keywords) == null) {
            _ = (if (ctx) |c| resolveLength(prefix[0], c, true, null) else length(prefix[0], false, "")) catch return null;
        }
        const sizes = prefix[size_offset..];
        if (sizes.len > 2) return error.Invalid;
        if (sizes.len == 2 and explicit_shape != null and same(explicit_shape.?, "circle")) return error.Invalid;
        const extent = if (sizes.len == 1) word(sizes[0], size_keywords) else null;
        if (explicit_shape) |shape| {
            if (sizes.len == 0 or extent != null) try out.add(shape);
        }
        for (sizes) |v| {
            const size = if (extent) |k| try one(k) else if (ctx) |c| try resolveLength(v, c, true, null) else try length(v, false, "");
            try joinPosition(&out, size);
        }
    }
    if (at) |i| {
        if (i + 1 == t.len) return error.Invalid;
        var source: Serial = .{};
        for (t[i + 1 ..]) |token| try joinPosition(&source, try one(token));
        const pos = if (ctx) |c| try computedObjectPosition(source.slice(), c) else try graphicPosition("object-position", source.slice());
        if (!same(pos.slice(), if (ctx == null) "center center" else "50% 50%")) {
            try joinPosition(&out, try one("at"));
            try joinPosition(&out, pos);
        }
    }
    return out;
}
fn pushGradientItem(out: *Serial, entry: Serial, count: *usize) Fault!void {
    if (count.* != 0) try out.add(", ");
    try out.add(entry.slice());
    count.* += 1;
}
fn gradient(name: []const u8, body: []const u8, ctx: ?LengthContext) Fault!Serial {
    var list: CssList = .{ .rest = body };
    var out = try one(name);
    try out.add("(");
    var item_count: usize = 0;
    var stops: usize = 0;
    var previous_hint = false;
    const conic = std.ascii.findIgnoreCase(name, "conic") != null;
    for (0..24) |i| {
        const item = (try list.next()) orelse {
            if (stops < 2 or previous_hint) return error.Invalid;
            try out.add(")");
            return out;
        };
        const p = try ShapeParts.read(item);
        const t = p.slice();
        if (i == 0) {
            if (try gradientPrelude(name, t, ctx)) |head| {
                if (head.len != 0) try pushGradientItem(&out, head, &item_count);
                continue;
            }
        }
        if (t.len == 0 or t.len > 3) return error.Invalid;
        const color = imageColor(t[0], ctx) catch |err| {
            if (t.len > 1 or stops == 0 or previous_hint) return err;
            const hint = try imageLength(t[0], ctx, conic);
            try pushGradientItem(&out, hint, &item_count);
            previous_hint = true;
            continue;
        };
        previous_hint = false;
        if (t.len == 1) {
            try pushGradientItem(&out, color, &item_count);
            stops += 1;
            continue;
        }
        if (ctx == null) {
            var stop = color;
            for (t[1..]) |raw| try joinPosition(&stop, try imageLength(raw, ctx, conic));
            try pushGradientItem(&out, stop, &item_count);
            stops += 1;
        } else for (t[1..]) |raw| {
            const pos = try imageLength(raw, ctx, conic);
            var stop = color;
            try joinPosition(&stop, pos);
            try pushGradientItem(&out, stop, &item_count);
            stops += 1;
        }
    }
    return error.Unsupported;
}
pub fn isColorImage(raw: []const u8) bool {
    const t = std.mem.trim(u8, raw, css_space);
    const open = std.mem.indexOfScalar(u8, t, '(') orelse return false;
    return word(t[0..open], "image linear-gradient radial-gradient conic-gradient repeating-linear-gradient repeating-radial-gradient repeating-conic-gradient") != null;
}
pub fn computedImage(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (word(raw, common_keywords ++ " none")) |key| return one(key);
    const input = try finishTransformMath(raw);
    const opening = std.mem.indexOfScalar(u8, input.slice(), '(') orelse return error.Invalid;
    const f = word(input.slice()[0..opening], "image linear-gradient radial-gradient conic-gradient repeating-linear-gradient repeating-radial-gradient repeating-conic-gradient") orelse return error.Unsupported;
    const body = trackFunction(input.slice(), f) orelse return error.Invalid;
    if (same(f, "image")) {
        var out = try one("image(");
        const color = try imageColor(std.mem.trim(u8, body, css_space), ctx);
        try out.add(color.slice());
        try out.add(")");
        return out;
    }
    return gradient(f, body, ctx);
}

pub fn isFilterProperty(name: []const u8) bool {
    return same(name, "filter") or same(name, "backdrop-filter");
}

fn filterLength(raw: []const u8, ctx: ?LengthContext, nonnegative: bool) Fault!Serial {
    try noPercent(raw);
    return if (ctx) |c| resolveLength(raw, c, nonnegative, null) else length(raw, !nonnegative, "");
}

fn filterAmount(raw: []const u8, ctx: ?LengthContext, capped: bool) Fault!Serial {
    if (raw.len == 0) return one(if (ctx != null) "1" else "");
    var out: Serial = .{};
    if (try calc(raw)) |e| {
        var percent = e.tag == .length_percent and e.had_percent and (e.used_units & ~(@as(u64, 1) << @backingInt(Unit.percent))) == 0;
        for (e.symbols[0..e.symbol_count]) |part| if (part.unit != .percent) {
            percent = false;
        };
        if (e.tag != .number and !percent) return error.Invalid;
        if (ctx) |c| {
            const n = if (percent) (try resolveExpr(e, c, 1, 0)).px else try resolveNumber(e, c, null, 0);
            try out.num(if (capped) std.math.clamp(n, 0, 1) else @max(n, 0));
        } else try e.emit(&out, true);
        return out;
    }
    const percent = std.mem.endsWith(u8, raw, "%");
    const n = number(if (percent) raw[0 .. raw.len - 1] else raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    if (n < 0) return error.Invalid;
    const unit_max: f64 = if (percent) 100 else 1;
    const amount = if (capped) @min(n, unit_max) else n;
    try out.num(if (ctx != null and percent) amount / 100 else amount);
    if (ctx == null and percent) try out.add("%");
    return out;
}

// Serialize simple URI references, never fetch or resolve a filter resource.
// Computed relative references require a document base, not supplied here.
fn filterUrl(raw: []const u8, computed: bool) Fault!Serial {
    if (raw.len == 0) return error.Unsupported;
    const quoted = raw[0] == '\'' or raw[0] == '"';
    if (quoted and (raw.len < 2 or raw[raw.len - 1] != raw[0])) return error.Invalid;
    const url = if (quoted) raw[1 .. raw.len - 1] else raw;
    for (url) |ch| {
        if (ch == '\\' or ch == '"' or ch == '\'' or ch < 32) return error.Unsupported;
        if (!quoted and (std.ascii.isWhitespace(ch) or ch == '(' or ch == ')')) return error.Invalid;
    }
    if (computed and !std.mem.startsWith(u8, url, "#")) {
        // Without invoking a URL engine, accept only an already canonical
        // HTTP(S) reference (no credentials, port, escapes or dot segments).
        const scheme = if (std.mem.startsWith(u8, url, "https://")) @as(usize, 8) else if (std.mem.startsWith(u8, url, "http://")) @as(usize, 7) else return error.Unsupported;
        const slash = std.mem.indexOfScalarPos(u8, url, scheme, '/') orelse return error.Unsupported;
        const host = url[scheme..slash];
        if (host.len == 0 or !std.ascii.isLower(host[host.len - 1]) or std.mem.indexOfScalar(u8, host, '.') == null) return error.Unsupported;
        var labels = std.mem.splitScalar(u8, host, '.');
        while (labels.next()) |label| {
            if (label.len == 0 or label[0] == '-' or label[label.len - 1] == '-') return error.Unsupported;
            for (label) |ch| if (!std.ascii.isLower(ch) and !std.ascii.isDigit(ch) and ch != '-') return error.Unsupported;
        }
        const path = url[slash..];
        const fragment = std.mem.indexOfScalar(u8, path, '#') orelse path.len;
        var segments = std.mem.splitScalar(u8, path[0..fragment], '/');
        while (segments.next()) |segment| if (same(segment, ".") or same(segment, "..")) return error.Unsupported;
        for (path) |ch| if (!std.ascii.isAlphanumeric(ch) and std.mem.indexOfScalar(u8, "-_/.~#", ch) == null) return error.Unsupported;
    }
    var out = try one("\"");
    try out.add(url);
    try out.add("\"");
    return out;
}

fn filterShadow(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    var storage: [4][]const u8 = undefined;
    var t = try valueTokens(raw, &storage);
    if (t.len < 2) return error.Invalid;
    const Color = @import("color_cssom.zig");
    var picked: ?Serial = null;
    if (t.len >= 3) {
        for ([_]usize{ 0, t.len - 1 }) |i| {
            if (atom(t[i]) != null or std.ascii.startsWithIgnoreCase(t[i], "calc(")) continue;
            const r = if (ctx) |c| Color.computed(t[i], .{ .current = c.current_color, .font_px = c.em, .scheme = c.filter_color_scheme }) else Color.specified(t[i]);
            switch (r) {
                .valid => |v| {
                    picked = try one(v.slice());
                    t = if (i == 0) t[1..] else t[0..i];
                    break;
                },
                .unsupported => return error.Unsupported,
                .invalid => {},
            }
        }
    }
    if (t.len < 2 or t.len > 3) return error.Invalid;
    var out: Serial = .{};
    if (picked == null and ctx != null) picked = try one(ctx.?.current_color orelse "rgb(0, 0, 0)");
    if (picked) |c| {
        try out.add(c.slice());
        try out.add(" ");
    }
    for (t, 0..) |x, i| {
        if (i > 0) try out.add(" ");
        const px = try filterLength(x, ctx, i == 2);
        try out.add(px.slice());
    }
    if (ctx != null and t.len == 2) try out.add(" 0px");
    return out;
}

fn valueFunctionToken(input: *[]const u8) Fault!?[]const u8 {
    while (true) {
        input.* = std.mem.trimStart(u8, input.*, css_space);
        if (!std.mem.startsWith(u8, input.*, "/*")) break;
        const close = std.mem.indexOfPos(u8, input.*, 2, "*/") orelse return error.Unsupported;
        input.* = input.*[close + 2 ..];
    }
    const raw = input.*;
    if (raw.len == 0) return null;
    var i: usize = 0;
    while (i < raw.len and (std.ascii.isAlphanumeric(raw[i]) or raw[i] == '-')) i += 1;
    if (i == 0 or i == raw.len or raw[i] != '(') return if (std.mem.indexOfScalar(u8, raw, '\\') != null) error.Unsupported else error.Invalid;
    var depth: u8 = 1;
    var quote: ?u8 = null;
    i += 1;
    while (i < raw.len) : (i += 1) {
        const ch = raw[i];
        if (ch == '\\') return error.Unsupported;
        if (quote) |q| {
            if (ch == q) quote = null;
            continue;
        }
        if (ch == '"' or ch == '\'') {
            quote = ch;
        } else if (ch == '/' and std.mem.startsWith(u8, raw[i..], "/*")) {
            const close = std.mem.indexOfPos(u8, raw, i + 2, "*/") orelse return error.Unsupported;
            i = close + 1;
        } else if (ch == '(') {
            if (depth == 8) return error.Unsupported;
            depth += 1;
        } else if (ch == ')') {
            depth -= 1;
            if (depth == 0) {
                input.* = raw[i + 1 ..];
                return raw[0 .. i + 1];
            }
        }
    }
    return error.Unsupported;
}

pub fn filterValue(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    if (raw.len > max_input) return error.Unsupported;
    if (word(raw, "none")) |w| return one(w);
    var remaining = raw;
    var out: Serial = .{};
    for (0..32) |i| {
        const piece = (try valueFunctionToken(&remaining)) orelse return if (i == 0) error.Invalid else out;
        const start = std.mem.indexOfScalar(u8, piece, '(') orelse return error.Invalid;
        const name = word(piece[0..start], "url blur hue-rotate drop-shadow brightness contrast saturate grayscale invert opacity sepia") orelse return error.Invalid;
        const body = std.mem.trim(u8, trackFunction(piece, name) orelse return error.Invalid, css_space);
        const value = if (same(name, "url"))
            try filterUrl(body, ctx != null)
        else if (same(name, "drop-shadow"))
            try filterShadow(body, ctx)
        else if (same(name, "blur"))
            (if (body.len == 0) try one(if (ctx != null) "0px" else "") else try filterLength(body, ctx, true))
        else if (same(name, "hue-rotate"))
            (if (body.len == 0) try one(if (ctx != null) "0deg" else "") else if (number(body) == 0) try one("0deg") else try cssAngleExpression(body, ctx))
        else
            try filterAmount(body, ctx, word(name, "grayscale invert opacity sepia") != null);
        if (i > 0) try out.add(" ");
        try out.add(name);
        try out.add("(");
        try out.add(value.slice());
        try out.add(")");
    }
    return if ((try valueFunctionToken(&remaining)) == null) out else error.Unsupported;
}

pub fn gridPlacementName(name: []const u8) bool {
    return word(name, "grid-area grid-row grid-column grid-row-start grid-row-end grid-column-start grid-column-end") != null;
}

const GridPlacementLine = struct { serial: Serial, name_only: bool = false };

fn gridIdent(raw: []const u8) Fault!Serial {
    if (raw.len == 0) return error.Invalid;
    if (std.mem.indexOfScalar(u8, raw, '\\') == null) {
        if (!nameWord(raw) or word(raw, common_keywords ++ " auto span default") != null) return error.Invalid;
        return one(raw);
    }
    // Bounded numeric escape for an initial digit, encoded canonically
    // with a terminating space, as required by CSSOM identifier serialization.
    var cursor: usize = 1;
    while (cursor < raw.len and cursor <= 6 and std.ascii.isHex(raw[cursor])) cursor += 1;
    if (raw[0] != '\\' or cursor == 1) return error.Unsupported;
    const decoded = std.fmt.parseInt(u32, raw[1..cursor], 16) catch return error.Unsupported;
    if (decoded < '0' or decoded > '9') return error.Unsupported;
    if (cursor < raw.len and std.mem.indexOfScalar(u8, css_space, raw[cursor]) != null) cursor += 1;
    var out = try one("\\3");
    try out.add(&.{@as(u8, @intCast(decoded))});
    try out.add(" ");
    for (raw[cursor..]) |ch| {
        if (!std.ascii.isAlphanumeric(ch) and ch != '-' and ch != '_' and ch < 0x80) return error.Unsupported;
        try out.add(&.{ch});
    }
    return out;
}

fn gridInteger(raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (trackFunction(raw, "min") != null or trackFunction(raw, "max") != null or trackFunction(raw, "clamp") != null) {
        var parser: Calc = .{ .raw = raw };
        const expression = try parser.primary();
        _ = try parser.white();
        if (parser.pos != raw.len or expression.tag != .number) return error.Invalid;
        var out: Serial = .{};
        if (context != null) {
            try out.num(@floor((try resolveNumber(expression, context.?, null, 0)) + 0.5));
        } else {
            try expression.emit(&out, true);
        }
        return out;
    }
    const parsed_integer = try integer(raw, false);
    if (context) |c| {
        if (try calc(raw) != null) {
            var out: Serial = .{};
            try out.num(@floor((try integerMath(raw, c)) + 0.5));
            return out;
        }
    }
    return parsed_integer;
}

fn gridPlacementLine(raw: []const u8, context: ?LengthContext) Fault!GridPlacementLine {
    // An escape can consume one whitespace code point. Keep that code
    // point in the first token; the identifier itself may be case-sensitive.
    const source = std.mem.trim(u8, raw, css_space);
    if (source.len == 0) return error.Invalid;
    if (same(source, "auto")) return .{ .serial = try one("auto") };
    if (source[0] == '\\' and std.mem.indexOfScalar(u8, source, '(') == null) {
        if (gridIdent(source)) |id| return .{ .serial = id, .name_only = true } else |_| {}
    }
    var lexer: Tokens = .{ .raw = source };
    var has_span = false;
    var suffix_span = false;
    var count: ?Serial = null;
    var name: ?Serial = null;
    while (lexer.next() catch return error.Unsupported) |token| {
        if (suffix_span) return error.Invalid;
        if (same(token, "span")) {
            if (has_span) return error.Invalid;
            has_span = true;
            // span && [ <integer> || <custom-ident> ] orders two
            // components; it cannot split the bracketed subgroup.
            suffix_span = name != null or count != null;
        } else if (gridInteger(token, context)) |amount| {
            if (count != null) return error.Invalid;
            count = amount;
        } else |err| {
            if (err == error.Unsupported and deferred(token) and std.mem.indexOfScalar(u8, token, '\\') == null) return err;
            if (name != null) return error.Invalid;
            name = try gridIdent(token);
        }
    }
    if (name == null and count == null) return error.Invalid;
    if (count) |n| if (number(n.slice())) |plain| {
        const is_math = std.mem.indexOfScalar(u8, source, '(') != null;
        if ((!has_span and plain == 0 or has_span and plain < 1) and !is_math) return error.Invalid;
        var normalized: Serial = .{};
        try normalized.num(std.math.clamp(if (has_span and is_math) @max(1, plain) else if (is_math and plain == 0) 1 else plain, -10000, 10000));
        count = normalized;
    };
    var out: Serial = .{};
    if (has_span) try out.add("span");
    if (count) |value| {
        if (!has_span or name == null or !same(value.slice(), "1")) {
            if (out.len != 0) try out.add(" ");
            try out.add(value.slice());
        }
    }
    if (name) |id| {
        if (out.len != 0) try out.add(" ");
        try out.add(id.slice());
    }
    return .{ .serial = out, .name_only = !has_span and count == null and name != null };
}

fn impliedGridLine(line: GridPlacementLine) Fault!GridPlacementLine {
    return if (line.name_only) line else .{ .serial = try one("auto") };
}

const GridPlacementParts = struct { lines: [4]GridPlacementLine = undefined, slots: usize };
fn parseGridPlacement(name: []const u8, raw: []const u8, context: ?LengthContext) Fault!GridPlacementParts {
    if (!gridPlacementName(name)) return error.Unsupported;
    const slots: usize = if (same(name, "grid-area")) 4 else if (word(name, "grid-row grid-column") != null) 2 else 1;
    var source = raw;
    var lines: [4]GridPlacementLine = undefined;
    var count: usize = 0;
    while (true) {
        if (count == slots) return error.Invalid;
        const end = shapeDelimiter(source, '/');
        lines[count] = try gridPlacementLine(if (end) |i| source[0..i] else source, context);
        count += 1;
        if (end) |i| source = source[i + 1 ..] else break;
    }
    for (count..slots) |i| lines[i] = try impliedGridLine(lines[if (i == 3) 1 else 0]);
    return .{ .lines = lines, .slots = slots };
}

/// Fully expanded grid line slots, using the same grammar as serialization.
pub fn gridPlacementComponents(name: []const u8, raw: []const u8) Fault![4]Serial {
    const parsed = try parseGridPlacement(name, raw, null);
    var result: [4]Serial = undefined;
    for (parsed.lines[0..parsed.slots], 0..) |line, i| result[i] = line.serial;
    return result;
}

pub fn gridPlacement(name: []const u8, raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords)) |wide| return one(wide);
    const parsed = try parseGridPlacement(name, raw, context);
    const lines = parsed.lines;
    var kept = parsed.slots;
    while (kept > 1) {
        const i = kept - 1;
        const implied = try impliedGridLine(lines[if (i == 3) 1 else 0]);
        if (!sameSerial(implied.serial, lines[i].serial)) break;
        kept -= 1;
    }
    var out: Serial = .{};
    for (lines[0..kept], 0..) |part, i| {
        if (i != 0) try out.add(" / ");
        try out.add(part.serial.slice());
    }
    return out;
}
fn parse(prop: Property, input: []const u8) Fault!Serial {
    if (input.len > max_input or !std.unicode.utf8ValidateSlice(input)) return error.Unsupported;
    if (prop.kind == .text_overflow) {
        var rest = input;
        const item = (try generatedComponent(&rest)) orelse return error.Invalid;
        if (try generatedComponent(&rest)) |other| {
            if (try generatedComponent(&rest) != null) return error.Invalid;
            return textOverflow(&.{ item, other });
        }
        if (word(item, common_keywords ++ " clip ellipsis")) |kw| return one(kw);
        if (item[0] == '"' or item[0] == '\'') return valueString(item);
        return textOverflow(&.{item});
    }
    if (prop.kind == .counter_value) return counterValue(prop.name, input, null);
    if (prop.kind == .font_alternates) {
        const closed = try finishTransformMath(input);
        var list: [8][]const u8 = undefined;
        const toks = try valueTokens(closed.slice(), &list);
        if (toks.len == 1) if (word(toks[0], common_keywords)) |kw| return one(kw);
        return fontAlternates(toks);
    }
    if (prop.kind == .dynamic_range_limit) return dynamicRangeLimit(input, null);
    if (prop.kind == .transform_list or prop.kind == .filter_list) {
        if (word(std.mem.trim(u8, input, css_space), "initial inherit unset revert revert-layer")) |w| return one(w);
        if (prop.kind == .transform_list) return transformList(input, null, same(prop.name, "-webkit-transform"));
    }
    if (prop.kind == .filter_list) return filterValue(input, null);
    if (prop.kind == .css_image or (same(prop.name, "shape-outside") and isColorImage(input))) return computedImage(input, null);
    if (prop.kind == .position_try) return positionTryValue(prop.name, input);
    if (prop.kind == .timeline_shorthand) return timelineShorthand(prop.name, input);
    if (prop.kind == .motion_path) {
        const source = if (std.ascii.startsWithIgnoreCase(input, "shape(")) try finishTransformMath(input) else try one(input);
        return motionPath(source.slice(), null);
    }
    if (prop.kind == .motion_offset) return offsetShorthand(input);
    if (prop.kind == .grid_template) return templateValue(prop.name, input);
    if (prop.kind == .track_list) return gridTrackValue(prop.name, input, null);
    if (prop.kind == .table_spacing) return tableSpacing(input, null);
    if (prop.kind == .clip_rect) return computeClipRect(input, null);
    if (prop.kind == .anchor_scope) return anchorScope(prop.name, input);
    if (prop.kind == .hyphen_character) return hyphenCharacter(input);
    if (prop.kind == .animation_range) return animationRange(prop.name, input);
    if (prop.kind == .custom_list) return customList(prop.name, input);
    if (prop.kind == .template_areas) return templateAreas(input);
    if (prop.kind == .animation_name) return animationName(input);
    if (prop.kind == .easing_list) return easingList(input, null);
    if (prop.kind == .corner_radius) return cornerRadius(prop.name, input);
    if (prop.kind == .color_scheme) return colorScheme(input);
    if (prop.kind == .graphics_layer) return graphicLayers(prop.name, input, null);
    if (prop.kind == .position) return graphicPosition(prop.name, input);
    if (prop.kind == .font_family) return fontFamilyValue(input);
    if (prop.kind == .font_language) return fontLanguageValue(input);
    if (prop.kind == .font_features or prop.kind == .font_variations) return fontTags(input, prop.kind == .font_variations, null);
    if (prop.kind == .shadow) return shadows(input, same(prop.name, "box-shadow"));
    if (prop.kind == .basic_shape) return shapeProperty(prop, input);
    if (prop.kind == .time_list) return timeValue(input, prop.name, false);
    if (same(prop.name, "animation-iteration-count")) return animationIterationCount(input, null);
    if (prop.kind == .scalar_list) return scalarList(input, prop);
    if (prop.kind == .keyword_list and std.mem.indexOfScalar(u8, input, ',') != null) return commaList(input, prop.words);
    var it: Tokens = .{ .raw = input };
    var list: [8][]const u8 = undefined;
    var n: usize = 0;
    while (it.next() catch return error.Unsupported) |piece| {
        if (n == list.len) return error.Invalid;
        if (piece.len >= 4 and same(piece[0..4], "var(")) return error.Unsupported;
        if (piece.len >= 4 and same(piece[0..4], "env(")) return error.Unsupported;
        list[n] = piece;
        n += 1;
    }
    if (n == 0) return error.Invalid;
    const tokens = list[0..n];
    const first = list[0];
    if (n == 1) if (word(first, "inherit initial unset revert revert-layer")) |wide| return one(wide);
    if (std.mem.indexOfScalar(u8, input, '\\') != null) return error.Unsupported;
    switch (prop.kind) {
        .initial_letter => return initialLetter(tokens),
        .hyphen_limit => return hyphenLimit(tokens, same(prop.name, "hyphenate-limit-lines")),
        .text_box => return textBox(tokens),
        .text_box_edge => return textBoxEdge(tokens),
        .transition_name => {
            if (n != 1) return error.Invalid;
            if (word(first, "none match-element")) |keyword| return one(keyword);
            if (!nameWord(first) or same(first, "default")) return error.Invalid;
            return one(first);
        },
        .sorted_flags => return sortedFlags(tokens, prop.words, if (same(prop.name, "position-visibility")) "always" else "none"),
        .white_space_shorthand => return whiteSpace(tokens),
        .overflow_clip_margin => return overflowClipMargin(tokens, null),
        .border_image => return borderImageTokens(prop.name, tokens, null),
        .font_size_adjust => return fontSizeAdjust(tokens, null),
        .logical_spacing => return logicalSpacing(prop.name, tokens),
        .ratio_value => return ratioValue(input),
        .size_pair => {
            if (tokens.len > 2) return error.Invalid;
            if (same(prop.name, "size")) {
                if (tokens.len == 1 and same(first, "auto")) return one("auto");
                const a = try noPercentLength(first, null, "");
                return if (tokens.len == 1) a else collapsePair(a, try noPercentLength(tokens[1], null, ""));
            }
            const a = try lengthFit(prop, first);
            return if (tokens.len == 1) a else collapsePair(a, try lengthFit(prop, tokens[1]));
        },
        .translate => return aestheticTranslate(tokens, null),
        .rotate => return rotateValue(tokens, null),
        .scale => return scaleValue(tokens, null),
        .decoration_inset => return decorationInsets(tokens),
        .border_short => return borderShort(tokens, prop.name),
        .font_alternates => return fontAlternates(tokens),
        .text_decoration => return textDecoration(tokens),
        .scroll_spacing => return scrollSpacing(scrollSpacingProperty(prop.name) orelse unreachable, tokens, null),
        .color_terms => {
            if (tokens.len == 1 and same(first, "auto")) return one("auto");
            if ((same(prop.name, "accent-color") or same(prop.name, "caret-color")) and tokens.len == 1) return colorToken(first);
            if (same(prop.name, "caret-color") and tokens.len == 2) {
                _ = try colorToken(first);
                if (!same(tokens[1], "auto")) _ = try colorToken(tokens[1]);
                // New two-color grammar is outside the supported Chromium
                // profile; do not label an unimplemented valid grammar invalid.
                return error.Unsupported;
            }
            if (!same(prop.name, "scrollbar-color") or tokens.len != 2) return error.Invalid;
            var out = try colorToken(first);
            const track = try colorToken(tokens[1]);
            try out.add(" ");
            try out.add(track.slice());
            return out;
        },
        .border_axis_color, .border_axis_style, .border_axis_width => {
            const shape = logicalBorder(prop.name) orelse physicalBorder(prop.name) orelse return error.Unsupported;
            if (tokens.len > shape.count) return error.Invalid;
            var values: [4]Serial = undefined;
            for (tokens, 0..) |value, i| values[i] = try borderComponent(prop.kind, value);
            return emitSides(values[0..tokens.len], true);
        },
        .contain => return contain(tokens),
        .track_list, .table_spacing => unreachable,
        .grid_flow => return gridFlow(tokens),
        .columns => return columnsValue(input, null),
        .intrinsic_size => return intrinsicTokens(tokens, same(prop.name, "contain-intrinsic-size"), null),
        .snap_type, .snap_align, .object_fit => return snapPair(prop.kind, tokens),
        .groups => return groupedWords(prop.name, tokens),
        .text_indent => return textIndent(tokens),
        .text_wrap => return textWrap(tokens),
        .flex_flow, .flex_wrap => return balancedWrap(tokens, prop.kind == .flex_flow),
        .margin_trim => return marginTrim(tokens),
        .custom_names => return customNames(tokens, prop.name),
        .text_fit => return textFitValue(tokens, null),
        .font_style => return specifiedFontStyle(tokens),
        .offset_rotate => return offsetRotate(tokens, null),
        .flex => return flex(tokens),
        .display => return display(tokens),
        .align_content, .justify_content, .align_items, .justify_items, .align_self, .justify_self => return alignParts(prop.kind, tokens),
        .place_content, .place_items, .place_self => return shorthandAlign(prop.kind, tokens),
        .margin, .padding, .inset => return quad(tokens, prop.kind),
        .overscroll => {
            if (n > 2) return error.Invalid;
            const x = word(first, prop.words) orelse return error.Invalid;
            if (n == 1) return one(x);
            const y = word(list[1], prop.words) orelse return error.Invalid;
            if (same(x, y)) return one(x);
            var out = try one(x);
            try out.add(" ");
            try out.add(y);
            return out;
        },
        .gap, .overflow => {
            if (n > 2) return error.Invalid;
            const a = if (prop.kind == .gap) try length(first, false, "normal") else try one(word(first, "visible hidden clip scroll auto overlay") orelse return error.Invalid);
            if (n == 1) return a;
            const b = if (prop.kind == .gap) try length(list[1], false, "normal") else try one(word(list[1], "visible hidden clip scroll auto overlay") orelse return error.Invalid);
            if (sameSerial(a, b)) return a;
            var out = a;
            try out.add(" ");
            try out.add(b.slice());
            return out;
        },
        .keyword, .keyword_list => {
            if (same(prop.name, "scrollbar-gutter") and n == 2 and ((same(first, "stable") and same(list[1], "both-edges")) or
                (same(first, "both-edges") and same(list[1], "stable")))) return one("stable both-edges");
            if (n != 1) return error.Invalid;
            if (same(prop.name, "ruby-overhang") and same(first, "none")) return one("spaces");
            return one(word(first, prop.words) orelse return error.Invalid);
        },
        else => {},
    }
    if (n != 1) return error.Invalid;
    return switch (prop.kind) {
        .font_palette => if (word(first, "normal light dark")) |w| one(w) else if (std.mem.startsWith(u8, first, "--") and nameWord(first)) one(first) else error.Invalid,
        .opacity => opacity(first),
        .text_size_adjust => textSizeAdjust(first, null),
        .flex_direction => one(word(first, "row row-reverse column column-reverse") orelse return error.Invalid),
        .flex_factor => factor(first),
        .flex_basis => basis(first),
        .legacy_line_clamp => if (same(first, "none")) one("none") else integerRangeToken(first, 1),
        .text_overflow => textOverflow(tokens),
        .integer, .integer_auto => integer(first, prop.kind == .integer_auto),
        .positive_integer => if (word(first, prop.words)) |w| one(w) else positiveInteger(first, false),
        .column_length => if (word(prop.name, "perspective -webkit-perspective") != null) perspectiveValue(first, null, same(prop.name, "-webkit-perspective")) else columnLength(first, null),
        .page_name => pageName(first),
        .shape_margin => length(first, false, ""),
        .column_rule_width => if (word(first, "thin medium thick")) |w| one(w) else noPercentLength(first, null, ""),

        .gap_side => length(first, false, "normal"),
        .length => if (same(prop.name, "offset-distance")) length(first, true, "") else prefixedLength(prop, first),
        .offset => withOffset(prop, first),
        .length_fit => lengthFit(prop, first),
        .tab_size => numberOrLength(first, prop.name),
        .font_size => length(first, false, "xx-small x-small small medium large x-large xx-large xxx-large smaller larger math"),
        .font_weight => fontWeight(first),
        .box => one(word(first, prop.words) orelse return error.Invalid),
        else => unreachable,
    };
}

// CSS Content 3 and Lists 3 values. This is CSSOM syntax/serialization only:
// it neither finds counters in the DOM nor triggers any image fetch.
fn valueString(raw: []const u8) Fault!Serial {
    var cursor: usize = 0;
    const value = try decodeQuoted(raw, &cursor);
    if (cursor != raw.len) return error.Invalid;
    var result: Serial = .{};
    try emitQuoted(&result, value.slice());
    return result;
}

fn emitGeneratedTerm(out: *Serial, term: []const u8) Fault!void {
    if (out.len != 0) try out.add(" ");
    try out.add(term);
}

/// CSS lexer for the small generated-value families. Slashes are separators
/// only outside strings and functions; optional escape whitespace is handled
/// by the quoted-string lexer rather than by splitting the source on spaces.
fn generatedComponent(remaining: *[]const u8) Fault!?[]const u8 {
    remaining.* = try trackSkip(remaining.*);
    const raw = remaining.*;
    if (raw.len == 0) return null;
    if (raw[0] == '/') {
        remaining.* = raw[1..];
        return raw[0..1];
    }
    if (raw[0] == '"' or raw[0] == '\'') {
        var end: usize = 0;
        _ = try decodeQuoted(raw, &end);
        remaining.* = raw[end..];
        return raw[0..end];
    }
    var i: usize = 0;
    var depth: usize = 0;
    while (i < raw.len) : (i += 1) {
        const ch = raw[i];
        if (depth == 0 and (std.mem.indexOfScalar(u8, css_space, ch) != null or ch == '/' or std.mem.startsWith(u8, raw[i..], "/*"))) break;
        if (depth != 0 and std.mem.startsWith(u8, raw[i..], "/*")) {
            const end = std.mem.indexOfPos(u8, raw, i + 2, "*/") orelse return error.Invalid;
            i = end + 1;
        } else if (ch == '\\') {
            i += 1;
            if (i == raw.len or std.mem.indexOfScalar(u8, "\n\r\x0c", raw[i]) != null) return error.Invalid;
        } else if (ch == '"' or ch == '\'') {
            var end: usize = 0;
            _ = try decodeQuoted(raw[i..], &end);
            i += end - 1;
        } else if (ch == '(') {
            if (depth == 8) return error.Unsupported;
            depth += 1;
        } else if (ch == ')') {
            if (depth == 0) return error.Invalid;
            depth -= 1;
        }
    }
    if (depth != 0 or i == 0) return error.Invalid;
    remaining.* = raw[i..];
    return raw[0..i];
}

pub fn quotePairs(raw: []const u8) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords ++ " none auto match-parent")) |kw| return one(kw);
    var rest = raw;
    var count: usize = 0;
    var out: Serial = .{};
    while (try generatedComponent(&rest)) |token| {
        if (count == 24) return error.Unsupported;
        const quote = try valueString(token);
        try emitGeneratedTerm(&out, quote.slice());
        count += 1;
    }
    if (count == 0 or count % 2 != 0) return error.Invalid;
    return out;
}

fn generatedUrl(raw: []const u8) Fault!Serial {
    const body = trackFunction(raw, "url") orelse return error.Invalid;
    const inside = std.mem.trim(u8, body, css_space);
    // The adapter has no URL base or fetch capability. Only fully quoted
    // strings that can be serialized without resolving are supported here.
    const encoded = try valueString(inside);
    var result = try one("url(");
    try result.add(encoded.slice());
    try result.add(")");
    return result;
}

fn generatedCounterStyle(raw: []const u8) Fault!Serial {
    if (trackFunction(raw, "symbols")) |inside| {
        var rest = inside;
        var style: []const u8 = "symbolic";
        var count: usize = 0;
        var result = try one("symbols(");
        var token = (try generatedComponent(&rest)) orelse return error.Invalid;
        var had_system = false;
        if (word(token, "cyclic numeric alphabetic symbolic fixed")) |system| {
            style = system;
            had_system = !same(system, "symbolic");
            if (had_system) try result.add(system);
            token = (try generatedComponent(&rest)) orelse return error.Invalid;
        }
        while (true) {
            if (count == 16) return error.Unsupported;
            if (trackFunction(token, "url") != null) return error.Invalid; // symbols() image values are not supported in Chromium's closed lane.
            const text = try valueString(token);
            if (count != 0 or had_system) try result.add(" ");
            try result.add(text.slice());
            count += 1;
            token = (try generatedComponent(&rest)) orelse break;
        }
        const minimum: usize = if (same(style, "numeric") or same(style, "alphabetic")) 2 else 1;
        if (count < minimum) return error.Invalid;
        try result.add(")");
        return result;
    }
    const builtins = "disc circle square disclosure-open disclosure-closed decimal decimal-leading-zero lower-roman upper-roman lower-greek lower-latin upper-latin armenian georgian lower-alpha upper-alpha";
    if (word(raw, builtins)) |builtin| return one(builtin);
    return counterIdent(raw);
}

pub fn markerTypeValue(raw: []const u8) Fault!Serial {
    const text = std.mem.trim(u8, raw, css_space);
    if (word(text, common_keywords ++ " none")) |kw| return one(kw);
    var rest = text;
    const item = (try generatedComponent(&rest)) orelse return error.Invalid;
    if (try generatedComponent(&rest) != null) return error.Invalid;
    return if (item[0] == '"' or item[0] == '\'') valueString(item) else generatedCounterStyle(item);
}

fn listMarkerShorthand(raw: []const u8) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords)) |kw| return one(kw);
    var rest = raw;
    var style: ?Serial = null;
    var image: ?Serial = null;
    var position: ?[]const u8 = null;
    var none_count: usize = 0;
    while (try generatedComponent(&rest)) |token| {
        if (same(token, "none")) {
            none_count += 1;
        } else if (word(token, "inside outside")) |pos| {
            if (position == null) position = pos else {
                if (style != null) return error.Invalid;
                style = try generatedCounterStyle(token);
            }
        } else if (std.ascii.startsWithIgnoreCase(token, "url(") or isColorImage(token)) {
            if (image != null) return error.Invalid;
            image = if (trackFunction(token, "url") != null) try generatedUrl(token) else try computedImage(token, null);
        } else {
            if (style != null or word(token, common_keywords) != null) return error.Invalid;
            style = try markerTypeValue(token);
        }
    }
    if (none_count > @as(usize, @intFromBool(style == null)) + @as(usize, @intFromBool(image == null))) return error.Invalid;
    if (none_count > 0 and style == null) style = try one("none");
    var result: Serial = .{};
    if (position) |pos| if (!same(pos, "outside") or (style != null and same(style.?.slice(), "outside"))) try emitGeneratedTerm(&result, pos);
    if (image) |v| try emitGeneratedTerm(&result, v.slice());
    if (style) |v| if (!same(v.slice(), "disc")) try emitGeneratedTerm(&result, v.slice());
    if (result.len != 0) return result;
    if (position != null or style != null) return one("outside");
    return error.Invalid;
}

fn generatedImageValue(raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (trackFunction(raw, "url") != null) {
        const url = try generatedUrl(raw);
        if (context != null and !std.ascii.startsWithIgnoreCase(url.slice(), "url(\"https://") and
            !std.ascii.startsWithIgnoreCase(url.slice(), "url(\"http://")) return error.Unsupported;
        return url;
    }
    if (isColorImage(raw)) return computedImage(raw, context);
    return error.Invalid;
}

pub fn listMarkerImage(raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords ++ " none")) |kw| return one(kw);
    var rest = raw;
    const term = (try generatedComponent(&rest)) orelse return error.Invalid;
    if (try generatedComponent(&rest) != null) return error.Invalid;
    return generatedImageValue(term, context);
}

fn cssContentCounter(raw: []const u8, plural: bool) Fault!Serial {
    const arg_body = trackFunction(raw, if (plural) "counters" else "counter") orelse return error.Invalid;
    var args: CssList = .{ .rest = arg_body, .string_terms = true };
    const name = try counterIdent((try args.next()) orelse return error.Invalid);
    var result = try one(if (plural) "counters(" else "counter(");
    try result.add(name.slice());
    if (plural) {
        const delimiter = try valueString((try args.next()) orelse return error.Invalid);
        try result.add(", ");
        try result.add(delimiter.slice());
    }
    if (try args.next()) |raw_style| {
        const style = try generatedCounterStyle(raw_style);
        if (!same(style.slice(), "decimal")) {
            try result.add(", ");
            try result.add(style.slice());
        }
    }
    if (try args.next() != null) return error.Invalid;
    try result.add(")");
    return result;
}

pub fn cssContentValue(raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords ++ " none normal")) |kw| return one(kw);
    const closed = if (isColorImage(raw) and std.mem.indexOfScalar(u8, raw, '"') == null and std.mem.indexOfScalar(u8, raw, '\'') == null)
        try finishTransformMath(raw)
    else
        try one(raw);
    var rest = closed.slice();
    var out: Serial = .{};
    var alt = false;
    var count: usize = 0;
    var after: usize = 0;
    while (try generatedComponent(&rest)) |token| {
        if (count + after >= 24) return error.Unsupported;
        if (std.mem.eql(u8, token, "/")) {
            if (alt or count == 0) return error.Invalid;
            alt = true;
            try out.add(" /");
            continue;
        }
        const term = if (token[0] == '"' or token[0] == '\'')
            try valueString(token)
        else if (trackFunction(token, "counter") != null)
            try cssContentCounter(token, false)
        else if (trackFunction(token, "counters") != null)
            try cssContentCounter(token, true)
        else if (!alt) blk: {
            if (word(token, "open-quote close-quote no-open-quote no-close-quote")) |q| break :blk try one(q);
            if (trackFunction(token, "url") != null or isColorImage(token)) break :blk try generatedImageValue(token, context);
            if (trackFunction(token, "attr")) |inside| {
                if (std.mem.trim(u8, inside, css_space).len == 0) return error.Invalid;
                return error.Unsupported; // DOM attribute substitutions require separate context.
            }
            return error.Invalid;
        } else return error.Invalid;
        try emitGeneratedTerm(&out, term.slice());
        if (alt) after += 1 else count += 1;
    }
    if (count == 0 or (alt and after == 0)) return error.Invalid;
    return out;
}

fn fontVariantValue(raw: []const u8) Fault!Serial {
    if (word(std.mem.trim(u8, raw, css_space), common_keywords ++ " normal none")) |kw| return one(kw);
    const groups = [_][]const u8{
        "common-ligatures no-common-ligatures",
        "discretionary-ligatures no-discretionary-ligatures",
        "historical-ligatures no-historical-ligatures",
        "contextual no-contextual",
        "small-caps all-small-caps petite-caps all-petite-caps unicase titling-caps",
        "", // typed alternates collected independently
        "lining-nums oldstyle-nums",
        "proportional-nums tabular-nums",
        "diagonal-fractions stacked-fractions",
        "ordinal",
        "slashed-zero",
        "jis78 jis83 jis90 jis04 simplified traditional",
        "full-width proportional-width",
        "ruby",
        "sub super",
        "text emoji unicode",
    };
    var present: [groups.len]?[]const u8 = @splat(null);
    var alternates: [7][]const u8 = undefined;
    var count: usize = 0;
    var rest = raw;
    while (try generatedComponent(&rest)) |tok| {
        if (word(tok, common_keywords ++ " normal none") != null) return error.Invalid;
        for (groups, 0..) |group, i| {
            if (word(tok, group)) |kw| {
                if (present[i] != null) return error.Invalid;
                present[i] = kw;
                break;
            }
        } else {
            if (count == alternates.len) return error.Invalid;
            if (std.ascii.startsWithIgnoreCase(tok, "var(") or std.ascii.startsWithIgnoreCase(tok, "env(")) return error.Unsupported;
            alternates[count] = tok;
            count += 1;
        }
    }
    const normalized_alt = if (count > 0) try fontAlternates(alternates[0..count]) else null;
    var result: Serial = .{};
    for (present, 0..) |component, i| {
        if (i == 5) if (normalized_alt) |alt| try emitGeneratedTerm(&result, alt.slice());
        if (component) |v| try emitGeneratedTerm(&result, v);
    }
    return if (result.len == 0) error.Invalid else result;
}

fn fontShorthandValue(raw: []const u8) Fault!Serial {
    const text = std.mem.trim(u8, raw, css_space);
    if (word(text, common_keywords)) |kw| return one(kw);
    if (word(text, "caption icon menu message-box small-caption status-bar") != null)
        return error.Unsupported; // system font serialization needs the host font state
    var rest = text;
    var style: ?Serial = null;
    var variant: ?[]const u8 = null;
    var weight: ?Serial = null;
    var stretch: ?[]const u8 = null;
    var defaults: usize = 0;
    var size: Serial = undefined;
    while (true) {
        const tok = (try generatedComponent(&rest)) orelse return error.Invalid;
        if (same(tok, "normal")) {
            defaults += 1;
        } else if (word(tok, "italic oblique")) |kw| {
            if (style != null) return error.Invalid;
            const after_style = rest;
            if (same(kw, "oblique")) {
                if (try generatedComponent(&rest)) |angle_token| {
                    if (cssAngle(angle_token) != null) {
                        style = try specifiedFontStyle(&.{ kw, angle_token });
                    } else {
                        rest = after_style;
                    }
                }
            }
            if (style == null) style = try one(kw);
        } else if (same(tok, "small-caps")) {
            if (variant != null) return error.Invalid;
            variant = "small-caps";
        } else if (word(tok, "ultra-condensed extra-condensed condensed semi-condensed semi-expanded expanded extra-expanded ultra-expanded")) |kw| {
            if (stretch != null) return error.Invalid;
            stretch = kw;
        } else if (word(tok, "bold bolder lighter")) |kw| {
            if (weight != null) return error.Invalid;
            weight = try one(kw);
        } else if (number(tok)) |n| {
            if (n == 0) {
                size = try one("0px");
                break;
            }
            if (n < 1 or n > 1000 or weight != null) return error.Invalid;
            weight = try fontWeightCanonical(tok);
        } else {
            size = try length(tok, false, "xx-small x-small small medium large x-large xx-large xxx-large larger smaller math");
            break;
        }
        if (defaults + @intFromBool(style != null) + @intFromBool(variant != null) + @intFromBool(weight != null) + @intFromBool(stretch != null) > 4)
            return error.Invalid;
    }
    var leading: ?Serial = null;
    {
        const after_size = rest;
        const next = (try generatedComponent(&rest)) orelse return error.Invalid;
        if (same(next, "/")) {
            const token = (try generatedComponent(&rest)) orelse return error.Invalid;
            leading = try numberOrLength(token, "line-height");
        } else {
            rest = after_size;
        }
    }
    const family = try fontFamilyValue(rest);
    var out: Serial = .{};
    if (style) |v| if (!same(v.slice(), "normal")) try emitGeneratedTerm(&out, v.slice());
    if (variant) |v| try emitGeneratedTerm(&out, v);
    if (weight) |v| if (!same(v.slice(), "400")) try emitGeneratedTerm(&out, v.slice());
    if (stretch) |v| try emitGeneratedTerm(&out, v);
    try emitGeneratedTerm(&out, size.slice());
    if (leading) |v| if (!same(v.slice(), "normal")) {
        try out.add(" / ");
        try out.add(v.slice());
    };
    try emitGeneratedTerm(&out, family.slice());
    return out;
}

fn fontWeightCanonical(raw: []const u8) Fault!Serial {
    const n = number(raw) orelse return error.Invalid;
    var out: Serial = .{};
    try out.num(n);
    return out;
}

/// The stock CSS-pixel profile floors the magnitude of a nonzero
/// outline length, retaining at least one pixel with the original sign.
pub fn computedOutlineLength(raw: []const u8, context: LengthContext, width: bool) Fault!Serial {
    if (width) {
        if (word(raw, "thin medium thick")) |keyword| {
            return one(if (same(keyword, "thin")) "1px" else if (same(keyword, "medium")) "3px" else "5px");
        }
    }
    try noPercent(raw);
    const math = try calc(raw);
    const expr = math orelse atom(raw) orelse return if (deferred(raw)) error.Unsupported else error.Invalid;
    if (expr.tag == .number) return if (math == null and expr.coeff[0] == 0) one("0px") else error.Invalid;
    if (width and math == null and expr.coeff[@backingInt(expr.first_unit)] < 0) return error.Invalid;
    const resolved = try resolveExpr(expr, context, null, 0);
    if (resolved.percent != null or !std.math.isFinite(resolved.px)) return error.Unsupported;
    const px = if (width) @max(0, resolved.px) else resolved.px;
    const magnitude = if (px == 0) 0 else @max(1, @floor(@abs(px)));
    var out: Serial = .{};
    try out.num(if (px < 0) -magnitude else magnitude);
    try out.add("px");
    return out;
}

// Closed computed shorthand: all three longhands explicit. Omitted or
// context-derived outline color/style require a separate cascade profile.
pub fn computedOutline(raw: []const u8, context: LengthContext) Fault!Serial {
    var raw_parts: [4][]const u8 = undefined;
    const canonical = try borderShort(try valueTokens(raw, &raw_parts), "outline");
    var parts: [3][]const u8 = undefined;
    const values = try valueTokens(canonical.slice(), &parts);
    if (values.len != 3) return error.Unsupported;
    const style = word(values[1], border_styles ++ " auto") orelse return error.Unsupported;
    if (word(style, "none hidden auto") != null or word(values[0], "auto currentcolor") != null) return error.Unsupported;
    const width = try computedOutlineLength(values[2], context, true);
    const color = switch (@import("color_cssom.zig").computed(values[0], .{ .font_px = context.em })) {
        .valid => |v| v,
        .invalid => return error.Invalid,
        .unsupported => return error.Unsupported,
    };
    var out = try one(color.slice());
    try emitGeneratedTerm(&out, style);
    try emitGeneratedTerm(&out, width.slice());
    return out;
}

const GapRule = enum {
    shorthand,
    width,
    style,
    color,
    inset,
    inset_pair,
    inset_edge,
    break_kind,
    visibility,
    overlap,

    fn initial(g: GapRule) []const u8 {
        return switch (g) {
            .shorthand => "medium",
            .width => "3px",
            .style => "none",
            .color => "currentcolor",
            .inset, .inset_pair, .inset_edge => "0px",
            .break_kind, .visibility => "normal",
            .overlap => "row-over-column",
        };
    }
};

fn gapRule(name: []const u8) ?GapRule {
    const p = if (std.ascii.startsWithIgnoreCase(name, "column-")) name["column-".len..] else if (std.ascii.startsWithIgnoreCase(name, "row-")) name["row-".len..] else name;
    if (same(p, "rule")) return .shorthand;
    if (same(p, "rule-width")) return .width;
    if (same(p, "rule-style")) return .style;
    if (same(p, "rule-color")) return .color;
    if (same(p, "rule-inset")) return .inset;
    if (word(p, "rule-inset-cap rule-inset-junction") != null) return .inset_pair;
    if (word(p, "rule-inset-start rule-inset-end") != null or
        (p.len != name.len and word(p, "rule-inset-cap-start rule-inset-cap-end rule-inset-junction-start rule-inset-junction-end") != null)) return .inset_edge;
    if (same(p, "rule-break")) return .break_kind;
    if (same(p, "rule-visibility-items")) return .visibility;
    if (same(name, "rule-overlap")) return .overlap;
    return null;
}

pub fn gapRuleInitial(name: []const u8) ?[]const u8 {
    return if (gapRule(name)) |g| g.initial() else null;
}

pub fn isGapPaintRule(name: []const u8) bool {
    const g = gapRule(name) orelse return false;
    return switch (g) {
        .shorthand, .width, .style, .color => true,
        else => false,
    };
}

pub fn gapNeedsColor(name: []const u8) bool {
    const g = gapRule(name) orelse return false;
    return g == .color or g == .shorthand;
}

pub fn gapRuleComputedInitial(name: []const u8, c: LengthContext) Fault!?Serial {
    if (!gapNeedsColor(name)) return null;
    return try gapRuleValue(name, gapRuleInitial(name).?, c);
}

pub fn lookupBorderStyle(raw: []const u8) ?bool {
    const style = word(raw, border_styles) orelse return null;
    return word(style, "none hidden") == null;
}

pub fn computedBorderThickness(raw: []const u8, lengths: LengthContext) Fault!Serial {
    // Border and gap paint widths use the same thin/medium/thick and
    // nonnegative <length> arithmetic. Device snapping belongs to the
    // consumer, not to this shared computed length kernel.
    return gapWidth(raw, lengths);
}

fn gapWidth(raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (word(raw, border_widths)) |w| {
        if (context == null) return one(w);
        return one(if (same(w, "thin")) "1px" else if (same(w, "medium")) "3px" else "5px");
    }
    if (trackFunction(raw, "min") != null or trackFunction(raw, "max") != null or trackFunction(raw, "clamp") != null or trackFunction(raw, "round") != null) {
        var parser: Calc = .{ .raw = raw };
        const expression = try parser.primary();
        _ = try parser.white();
        if (parser.pos != raw.len or expression.tag != .length_percent or expression.had_percent) return error.Invalid;
        var out: Serial = .{};
        if (context) |c| {
            const resolved = try resolveExpr(expression, c, null, 0);
            try out.num(@max(0, resolved.px));
            try out.add("px");
        } else try expression.emit(&out, true);
        return out;
    }
    return noPercentLength(raw, context, "");
}

fn gapColor(raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (context) |c| return switch (@import("color_cssom.zig").computed(raw, .{
        .current = c.current_color,
        .font_px = c.em,
        .scheme = c.filter_color_scheme,
    })) {
        .valid => |v| one(v.slice()),
        .invalid => error.Invalid,
        .unsupported => error.Unsupported,
    };
    return colorToken(raw);
}

fn gapShorthandAtoms(raw: []const u8, context: ?LengthContext) Fault![3]Serial {
    var buffer: [8][]const u8 = undefined;
    const parts = try valueTokens(raw, &buffer);
    if (parts.len > 3) return error.Invalid;
    var width: ?Serial = null;
    var style: ?Serial = null;
    var color: ?Serial = null;
    for (parts) |p| {
        if (word(p, border_styles)) |st| {
            if (style != null) return error.Invalid;
            style = try one(st);
        } else if (gapWidth(p, context)) |w| {
            if (width != null) return error.Invalid;
            width = w;
        } else |e| {
            if (color != null) return error.Invalid;
            color = gapColor(p, context) catch |ce| return if (e == error.Unsupported and ce == error.Invalid) e else ce;
        }
    }
    return .{
        width orelse try one(if (context == null) "medium" else "3px"),
        style orelse try one("none"),
        color orelse try gapColor("currentcolor", context),
    };
}

fn appendGapAtom(out: *Serial, components: [3][]const u8, computed: bool) Fault!void {
    var serialized_part: Serial = .{};
    for (components, [_][]const u8{ "medium", "none", "currentcolor" }, 0..) |component, initial, i| {
        if ((computed and i != 1) or !same(component, initial)) try emitGeneratedTerm(&serialized_part, component);
    }
    try out.add(if (serialized_part.len == 0) "medium" else serialized_part.slice());
}

fn gapShorthand(raw: []const u8, context: ?LengthContext) Fault!Serial {
    const components = try gapShorthandAtoms(raw, context);
    var out: Serial = .{};
    try appendGapAtom(&out, .{ components[0].slice(), components[1].slice(), components[2].slice() }, context != null);
    return out;
}

fn gapAtom(g: GapRule, raw: []const u8, context: ?LengthContext) Fault!Serial {
    return switch (g) {
        .shorthand => gapShorthand(raw, context),
        .width => gapWidth(raw, context),
        .style => one(word(raw, border_styles) orelse return error.Invalid),
        .color => gapColor(raw, context),
        else => unreachable,
    };
}

fn gapTrim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\n\r\x0c");
}

fn gapRepeatCount(raw: []const u8, context: ?LengthContext) Fault!Serial {
    if (word(raw, "auto")) |a| return one(a);
    const serialized = try gridInteger(raw, context);
    if (number(serialized.slice())) |n| {
        if (n >= 1) return serialized;
        if ((try calc(raw)) != null and context != null) return one("1");
        return error.Invalid;
    }
    return serialized;
}

fn gapRuleList(g: GapRule, input: []const u8, context: ?LengthContext) Fault!Serial {
    var remaining = input;
    var out: Serial = .{};
    var did_auto = false;
    var items: usize = 0;
    while (true) {
        if (items == 32) return error.Unsupported;
        const comma = shapeDelimiter(remaining, ',');
        const t = gapTrim(if (comma) |i| remaining[0..i] else remaining);
        if (t.len == 0) return error.Invalid;
        if (items > 0) try out.add(", ");
        if (trackFunction(t, "repeat")) |body| {
            const divide = shapeDelimiter(body, ',') orelse return error.Invalid;
            const count = try gapRepeatCount(gapTrim(body[0..divide]), context);
            if (same(count.slice(), "auto")) {
                if (did_auto) return error.Invalid;
                did_auto = true;
            }
            try out.add("repeat(");
            try out.add(count.slice());
            var inner = body[divide + 1 ..];
            var n: usize = 0;
            while (true) {
                if (n == 32) return error.Unsupported;
                const sep = shapeDelimiter(inner, ',');
                const item = gapTrim(if (sep) |i| inner[0..i] else inner);
                if (item.len == 0) return error.Invalid;
                const atom_value = try gapAtom(g, item, context);
                try out.add(", ");
                try out.add(atom_value.slice());
                n += 1;
                if (sep) |i| inner = inner[i + 1 ..] else break;
            }
            try out.add(")");
        } else {
            const one_item = try gapAtom(g, t, context);
            try out.add(one_item.slice());
        }
        items += 1;
        if (comma) |i| remaining = remaining[i + 1 ..] else break;
    }
    return out;
}

const GapListCursor = struct {
    rest: ?[]const u8,
    fn next(self: *GapListCursor) ?[]const u8 {
        const raw = self.rest orelse return null;
        const comma = shapeDelimiter(raw, ',');
        self.rest = if (comma) |i| raw[i + 1 ..] else null;
        return gapTrim(if (comma) |i| raw[0..i] else raw);
    }
};

/// Setter expansion preserves every comma/repeat level and explicit
/// defaults. It is not legal to use the grammar's painted list cycling
/// when determining what CSSStyleDeclaration stores for each longhand.
pub fn gapShorthandComponents(raw: []const u8) Fault![3]Serial {
    // Reuse complete shape admission before expanding any component.
    _ = try gapRuleValue("rule", raw, null);
    var out: [3]Serial = @splat(.{});
    var list: GapListCursor = .{ .rest = raw };
    var first = true;
    while (list.next()) |entry| {
        if (!first) for (&out) |*x| try x.add(", ");
        first = false;
        if (trackFunction(entry, "repeat")) |body| {
            const separator = shapeDelimiter(body, ',') orelse return error.Invalid;
            const count = try gapRepeatCount(gapTrim(body[0..separator]), null);
            for (&out) |*x| {
                try x.add("repeat(");
                try x.add(count.slice());
            }
            var nested: GapListCursor = .{ .rest = body[separator + 1 ..] };
            while (nested.next()) |piece| {
                const parts = try gapShorthandAtoms(piece, null);
                for (&out, parts) |*x, part| {
                    try x.add(", ");
                    try x.add(part.slice());
                }
            }
            for (&out) |*x| try x.add(")");
        } else {
            const parts = try gapShorthandAtoms(entry, null);
            for (&out, parts) |*x, part| try x.add(part.slice());
        }
    }
    return out;
}

/// CSSOM may only project a shorthand if all three independently stored
/// longhands have coincident list/repeat structure. Painting may instead
/// use each property's independent repeating list; that is a different
/// operation from serialization.
pub fn gapShorthandFromLonghands(components: [3][]const u8, context: ?LengthContext) Fault!?Serial {
    var clean: [3]Serial = undefined;
    for (components, [_]GapRule{ .width, .style, .color }, 0..) |part, g, i| {
        clean[i] = try gapRuleList(g, part, context);
    }
    var lists = [3]GapListCursor{ .{ .rest = clean[0].slice() }, .{ .rest = clean[1].slice() }, .{ .rest = clean[2].slice() } };
    var out: Serial = .{};
    while (lists[0].next()) |w| {
        const st = lists[1].next() orelse return null;
        const color = lists[2].next() orelse return null;
        if (out.len != 0) try out.add(", ");
        if (trackFunction(w, "repeat")) |body| {
            const a = shapeDelimiter(body, ',') orelse unreachable;
            const second = trackFunction(st, "repeat") orelse return null;
            const third = trackFunction(color, "repeat") orelse return null;
            const b = shapeDelimiter(second, ',') orelse unreachable;
            const c = shapeDelimiter(third, ',') orelse unreachable;
            const count = gapTrim(body[0..a]);
            if (!same(count, gapTrim(second[0..b])) or !same(count, gapTrim(third[0..c]))) return null;
            try out.add("repeat(");
            try out.add(count);
            var ws: GapListCursor = .{ .rest = body[a + 1 ..] };
            var styles: GapListCursor = .{ .rest = second[b + 1 ..] };
            var colors: GapListCursor = .{ .rest = third[c + 1 ..] };
            while (ws.next()) |item| {
                const ss = styles.next() orelse return null;
                const cc = colors.next() orelse return null;
                try out.add(", ");
                try appendGapAtom(&out, .{ item, ss, cc }, context != null);
            }
            if (styles.next() != null or colors.next() != null) return null;
            try out.add(")");
        } else {
            if (trackFunction(st, "repeat") != null or trackFunction(color, "repeat") != null) return null;
            try appendGapAtom(&out, .{ w, st, color }, context != null);
        }
    }
    if (lists[1].next() != null or lists[2].next() != null) return null;
    return out;
}

fn gapInsetPair(raw: []const u8, context: ?LengthContext, count: usize) Fault![2]Serial {
    var tokens: [4][]const u8 = undefined;
    const t = try valueTokens(raw, &tokens);
    if (t.len > count) return error.Invalid;
    var parts: [2]Serial = undefined;
    for (t, 0..) |fragment, i| {
        parts[i] = if (word(fragment, "overlap-join")) |w| try one(w) else if (context) |c|
            try resolveLength(fragment, c, false, null)
        else
            try length(fragment, true, "");
    }
    if (t.len == 1) parts[1] = parts[0];
    return parts;
}

pub fn gapRuleValue(name: []const u8, raw: []const u8, context: ?LengthContext) Fault!Serial {
    const g = gapRule(name) orelse return error.Unsupported;
    if (raw.len > max_input or !std.unicode.utf8ValidateSlice(raw)) return error.Unsupported;
    const t = gapTrim(raw);
    if (word(t, "inherit initial unset revert revert-layer")) |w| return one(w);
    if (std.mem.indexOfScalar(u8, t, '\\') != null or std.ascii.startsWithIgnoreCase(t, "env(") or std.ascii.startsWithIgnoreCase(t, "var(")) return error.Unsupported;
    return switch (g) {
        .shorthand, .width, .style, .color => gapRuleList(g, t, context),
        .break_kind => one(word(t, "normal none intersection") orelse return error.Invalid),
        .visibility => one(word(t, "normal all around between") orelse return error.Invalid),
        .overlap => one(word(t, "row-over-column column-over-row") orelse return error.Invalid),
        .inset_edge => (try gapInsetPair(t, context, 1))[0],
        .inset_pair => blk: {
            const p = try gapInsetPair(t, context, 2);
            var out = p[0];
            if (!sameSerial(p[0], p[1])) try emitGeneratedTerm(&out, p[1].slice());
            break :blk out;
        },
        .inset => blk: {
            const slash = shapeDelimiter(t, '/');
            const cap = try gapInsetPair(if (slash) |i| t[0..i] else t, context, 2);
            const junction = if (slash) |i| try gapInsetPair(t[i + 1 ..], context, 2) else cap;
            var out = cap[0];
            if (sameSerial(cap[0], cap[1]) and sameSerial(cap[0], junction[0]) and sameSerial(junction[0], junction[1])) break :blk out;
            try emitGeneratedTerm(&out, cap[1].slice());
            try emitGeneratedTerm(&out, "/");
            try emitGeneratedTerm(&out, junction[0].slice());
            try emitGeneratedTerm(&out, junction[1].slice());
            break :blk out;
        },
    };
}

pub fn borderShapeValue(raw: []const u8, context: ?LengthContext) Fault!Serial {
    const input = gapTrim(raw);
    if (word(input, "none inherit initial unset revert revert-layer")) |w| return one(w);
    if (raw.len > max_input) return error.Unsupported;
    var tokens: [5][]const u8 = undefined;
    const t = try valueTokens(input, &tokens);
    var shapes: [2]Serial = undefined;
    var boxes: [2]?[]const u8 = @splat(null);
    var i: usize = 0;
    var n: usize = 0;
    while (i < t.len) {
        if (n == shapes.len) return error.Invalid;
        // Corner-radius keywords in basic shapes are not exposed by the
        // Chromium profile's border-shape path. Do not reject a draft grammar
        // as universally invalid, nor admit it to a stable-profile parse.
        for ([_][]const u8{ "closest-corner", "farthest-corner" }) |keyword| {
            if (t[i].len >= keyword.len) for (0..t[i].len - keyword.len + 1) |offset| {
                if (same(t[i][offset..][0..keyword.len], keyword)) return error.Unsupported;
            };
        }
        shapes[n] = try shapeFunctionAt(t[i], context);
        i += 1;
        if (i < t.len) {
            boxes[n] = word(t[i], "margin-box border-box padding-box content-box half-border-box fill-box stroke-box view-box");
            if (boxes[n] != null) i += 1;
        }
        n += 1;
    }
    const collapsed = n == 2 and sameSerial(shapes[0], shapes[1]) and
        same(boxes[0] orelse "border-box", boxes[1] orelse "padding-box");
    if (collapsed) n = 1;
    var out: Serial = .{};
    for (0..n) |j| {
        try emitGeneratedTerm(&out, shapes[j].slice());
        const def = if (n == 1) "half-border-box" else if (j == 0) "border-box" else "padding-box";
        if (boxes[j]) |b| {
            if (collapsed and context == null and same(b, def)) return error.Unsupported;
            if (!same(b, def)) try emitGeneratedTerm(&out, b);
        }
    }
    return out;
}

fn zoomSpecified(raw: []const u8) Fault!Serial {
    const input = gapTrim(raw);
    if (word(input, "normal initial inherit unset revert revert-layer")) |w| return one(w);
    if (try calc(input)) |e| {
        if (e.tag != .number and (e.tag != .length_percent or !e.had_percent or e.used_units != @as(u64, 1) << @backingInt(Unit.percent))) return error.Invalid;
        var out: Serial = .{};
        try e.emit(&out, true);
        return out;
    }
    if (deferred(input)) return error.Unsupported;
    const e = atom(input) orelse return error.Invalid;
    if (e.first_unit != .number and e.first_unit != .percent) return error.Invalid;
    if (e.coeff[@backingInt(e.first_unit)] < 0) return error.Invalid;
    var out: Serial = .{};
    try e.emit(&out, false);
    return out;
}

pub fn cornerShapeArity(name: []const u8) ?usize {
    if (same(name, "corner-shape")) return 4;
    if (word(name, "corner-top-shape corner-right-shape corner-bottom-shape corner-left-shape corner-inline-start-shape corner-inline-end-shape corner-block-start-shape corner-block-end-shape") != null) return 2;
    if (word(name, "corner-top-left-shape corner-top-right-shape corner-bottom-left-shape corner-bottom-right-shape corner-start-start-shape corner-start-end-shape corner-end-start-shape corner-end-end-shape") != null) return 1;
    return null;
}

fn superellipse(raw: []const u8, ctx: ?LengthContext) Fault!Serial {
    const types = [_]struct { []const u8, []const u8 }{
        .{ "round", "1" },
        .{ "scoop", "-1" },
        .{ "notch", "-infinity" },
        .{ "bevel", "0" },
        .{ "squircle", "2" },
        .{ "square", "infinity" },
    };
    var out = try one("superellipse(");
    if (trackFunction(raw, "superellipse")) |body| {
        const input = gapTrim(body);
        if (word(input, "infinity -infinity")) |constant| {
            try out.add(constant);
        } else if (try calc(input)) |e| {
            if (e.tag != .number) return error.Invalid;
            if (ctx) |c| try out.num(try resolveNumber(e, c, null, 0)) else try e.emit(&out, true);
        } else {
            const e = atom(input) orelse return if (deferred(input)) error.Unsupported else error.Invalid;
            if (e.tag != .number) return error.Invalid;
            try out.num(e.coeff[@backingInt(Unit.number)]);
        }
    } else {
        for (types) |item| {
            if (same(item[0], raw)) {
                if (ctx == null) return one(item[0]);
                try out.add(item[1]);
                break;
            }
        } else return error.Invalid;
    }
    try out.add(")");
    return out;
}

pub fn cornerShapeValue(name: []const u8, value: []const u8, ctx: ?LengthContext) Fault!Serial {
    const input = gapTrim(value);
    const count = cornerShapeArity(name) orelse return error.Unsupported;
    if (word(input, "inherit initial unset revert revert-layer")) |w| return one(w);
    if (value.len > max_input) return error.Unsupported;
    var scratch: [4][]const u8 = undefined;
    const t = try valueTokens(input, &scratch);
    if (t.len > count) return error.Invalid;
    var segments: [4]Serial = undefined;
    for (t, 0..) |raw, i| segments[i] = try superellipse(raw, ctx);
    // Preserve author shape names in specified CSSOM. Only computed
    // shapes identify a keyword with the numerically equal superellipse.
    if (t.len == 4 and sameSerial(segments[1], segments[3])) {
        if (sameSerial(segments[0], segments[2])) return emitSides(segments[0..2], true);
        return emitSides(segments[0..3], true);
    }
    return emitSides(segments[0..t.len], true);
}

const stretch_keywords = [_][]const u8{
    "ultra-condensed", "extra-condensed", "condensed",      "semi-condensed", "normal",
    "semi-expanded",   "expanded",        "extra-expanded", "ultra-expanded",
};
const stretch_percentages = [_][]const u8{ "50%", "62.5%", "75%", "87.5%", "100%", "112.5%", "125%", "150%", "200%" };

/// Chromium exposes the legacy property name font-stretch. Do not pretend
/// that the separate CSS Fonts draft property name font-width is exposed.
pub fn fontStretchValue(input: []const u8, context: ?LengthContext) Fault!Serial {
    if (input.len > max_input or !std.unicode.utf8ValidateSlice(input)) return error.Unsupported;
    const raw = gapTrim(input);
    if (word(raw, common_keywords)) |wide| return one(wide);
    for (stretch_keywords, stretch_percentages) |keyword, percentage| {
        if (same(raw, keyword)) return one(if (context == null) keyword else percentage);
    }
    if (try calc(raw)) |e| {
        const mask: u64 = @as(u64, 1) << @backingInt(Unit.percent);
        if (!e.had_percent or (e.used_units & ~mask) != 0) return error.Invalid;
        for (e.symbols[0..e.symbol_count]) |term| if (term.unit != .percent) return error.Invalid;
        var out: Serial = .{};
        if (context) |c| {
            const value = try resolveExpr(e, c, null, 0);
            try out.num(@max(0, value.percent orelse 0));
            try out.add("%");
        } else try e.emit(&out, true);
        return out;
    }
    if (raw.len == 0 or raw[raw.len - 1] != '%') return if (deferred(raw)) error.Unsupported else error.Invalid;
    const n = number(raw[0 .. raw.len - 1]) orelse return error.Invalid;
    if (n < 0) return error.Invalid;
    var out: Serial = .{};
    try out.num(n);
    try out.add("%");
    return out;
}

test "font stretch grammar retains percentage math without admitting dimensional results" {
    try expect("font-stretch", "ExTrA-Condensed", "extra-condensed");
    try expect("font-stretch", "calc(120% - 20%)", "calc(100%)");
    try std.testing.expect(specified("font-stretch", "calc(1px - 1px + 20%)") == .invalid);
    try std.testing.expect(specified("font-stretch", "-5%") == .invalid);
    try std.testing.expect(specified("font-width", "125%") == .unsupported);
}

pub fn containerInitial(property: []const u8) ?[]const u8 {
    if (same(property, "container-type")) return "normal";
    if (word(property, "container container-name") != null) return "none";
    return null;
}

fn containerType(raw: []const u8) Fault!Serial {
    var rest = raw;
    var size: ?[]const u8 = null;
    var scroll = false;
    var anchor = false;
    while (try counterToken(&rest)) |tok| {
        if (word(tok, "size inline-size")) |kind| {
            if (size != null) return error.Invalid;
            size = kind;
        } else if (same(tok, "scroll-state")) {
            if (scroll) return error.Invalid;
            scroll = true;
        } else if (same(tok, "anchored")) {
            if (anchor) return error.Invalid;
            anchor = true;
        } else if (same(tok, "normal")) {
            if (size != null or scroll or anchor or try counterToken(&rest) != null) return error.Invalid;
            return one("normal");
        } else return if (deferred(tok) or std.mem.indexOfScalar(u8, tok, '\\') != null) error.Unsupported else error.Invalid;
    }
    if (size == null and !scroll and !anchor) return error.Invalid;
    var out: Serial = .{};
    if (size) |kind| try out.add(kind);
    if (scroll) {
        if (out.len != 0) try out.add(" ");
        try out.add("scroll-state");
    }
    if (anchor) {
        if (out.len != 0) try out.add(" ");
        try out.add("anchored");
    }
    return out;
}

fn containerNames(raw: []const u8) Fault!Serial {
    var rest = raw;
    var out: Serial = .{};
    while (try counterToken(&rest)) |tok| {
        if (same(tok, "none")) {
            if (out.len != 0 or try counterToken(&rest) != null) return error.Invalid;
            return one("none");
        }
        if (trackFunction(tok, "var") != null or trackFunction(tok, "env") != null or trackFunction(tok, "attr") != null or trackFunction(tok, "ident") != null) return error.Unsupported;
        if (trackFunction(tok, "calc") != null) return error.Invalid;
        const ident = try counterIdent(tok);
        if (word(ident.slice(), "and or not") != null) return error.Invalid;
        if (out.len != 0) try out.add(" ");
        try out.add(ident.slice());
    }
    if (out.len == 0) return error.Invalid;
    return out;
}

pub fn containerValue(property: []const u8, input: []const u8) Fault!Serial {
    if (input.len > max_input or !std.unicode.utf8ValidateSlice(input)) return error.Unsupported;
    const raw = gapTrim(input);
    if (word(raw, common_keywords)) |wide| return one(wide);
    if (same(property, "container-type")) return containerType(raw);
    if (same(property, "container-name")) return containerNames(raw);
    if (!same(property, "container")) return error.Unsupported;
    // Only an unescaped slash between the name list and type list separates
    // the two longhands. An escaped slash can be part of a custom identifier.
    var cursor: usize = 0;
    while (cursor < raw.len) : (cursor += 1) {
        if (raw[cursor] == '\\') {
            cursor += 1;
        } else if (std.mem.startsWith(u8, raw[cursor..], "/*")) {
            const end = std.mem.indexOf(u8, raw[cursor + 2 ..], "*/") orelse return error.Invalid;
            cursor += end + 3;
        } else if (raw[cursor] == '/') {
            var out = try containerNames(raw[0..cursor]);
            const kind = try containerType(raw[cursor + 1 ..]);
            if (!same(kind.slice(), "normal")) {
                try out.add(" / ");
                try out.add(kind.slice());
            }
            return out;
        }
    }
    return containerNames(raw);
}

test "container declarations keep name case and duplicates and order independent types" {
    try expect("container", "MoD MoD/anchored scroll-state inline-size", "MoD MoD / inline-size scroll-state anchored");
    try expect("container", "MoD / normal", "MoD");
    try expect("container", "foo\\/bar/size", "foo\\/bar / size");
    try expect("container-name", "\\!escaped", "\\!escaped");
    try expect("container-type", "scroll-state /**/ Size", "size scroll-state");
    for ([_][]const u8{ "normal scroll-state", "size inline-size", "anchored anchored" }) |bad|
        try std.testing.expect(specified("container-type", bad) == .invalid);
    for ([_][]const u8{ "not", "A oR", "none foo", "3px" }) |bad|
        try std.testing.expect(specified("container-name", bad) == .invalid);
}

/// Pending-substitution values in CSSOM retain authored token spellings;
/// parsing the shape first would reject valid CSS variables inside it.
fn clipPending(raw: []const u8) Fault!?Serial {
    if (raw.len > max_input or !std.unicode.utf8ValidateSlice(raw)) return error.Unsupported;
    if (std.mem.indexOfScalar(u8, raw, '!') != null) return null;
    const inspect = @import("conditional_value.zig").inspect(raw) catch return null;
    if (!inspect.has_var) return null;
    var from: ?usize = null;
    var end: usize = 0;
    var i: usize = 0;
    while (i < raw.len) {
        if (std.mem.indexOfScalar(u8, css_space, raw[i]) != null) {
            i += 1;
            continue;
        }
        if (std.mem.startsWith(u8, raw[i..], "/*")) {
            i = (std.mem.indexOfPos(u8, raw, i + 2, "*/") orelse return error.Invalid) + 2;
            continue;
        }
        if (from == null) from = i;
        const quote = raw[i];
        i += 1;
        if (quote == '\'' or quote == '"') {
            while (i < raw.len and raw[i] != quote) {
                if (raw[i] == '\\') i += 1;
                i += 1;
            }
            if (i >= raw.len) return error.Invalid;
            i += 1;
        }
        end = i;
    }
    return try one(raw[(from orelse return error.Invalid)..end]);
}

/// Preserve optional specified mode; the resolved value supplies links
/// only for a real before/after scroll-marker group.
pub fn scrollMarkerGroup(raw: []const u8, computed: bool) Fault!Serial {
    if (raw.len > max_input) return error.Unsupported;
    var slots: [8][]const u8 = undefined;
    const terms = try valueTokens(raw, &slots);
    if (terms.len == 0 or terms.len > 2) return error.Invalid;
    if (terms.len == 1) if (word(terms[0], common_keywords ++ " none")) |kw| return one(kw);
    const pos = word(terms[0], "before after") orelse return error.Invalid;
    var result = try one(pos);
    if (terms.len == 2 or computed) {
        const mode = if (terms.len == 2) word(terms[1], "tabs links") orelse return error.Invalid else "links";
        try result.add(" ");
        try result.add(mode);
    }
    return result;
}

/// Borrow exact color-component tokens for the native scrollbar material.
pub fn scrollbarColorParts(raw: []const u8) Fault!?[2][]const u8 {
    var storage: [8][]const u8 = undefined;
    const tokens = storage[0..try tokenList(raw, &storage)];
    if (tokens.len == 1 and same(tokens[0], "auto")) return null;
    if (tokens.len != 2) return error.Invalid;
    for (tokens) |part| switch (@import("color_cssom.zig").specified(part)) {
        .valid => {},
        .invalid => return error.Invalid,
        .unsupported => return error.Unsupported,
    };
    return .{ tokens[0], tokens[1] };
}

pub fn specified(property: []const u8, value: []const u8) Answer {
    if (same(property, "scroll-marker-group")) return .{ .valid = scrollMarkerGroup(value, false) catch |err| return switch (err) {
        error.Invalid => .invalid,
        error.Unsupported => .unsupported,
    } };
    if (same(property, "animation-timeline")) {
        if (value.len > max_input or !std.unicode.utf8ValidateSlice(value)) return .unsupported;
        return .{ .valid = animationTimelineValue(value) catch |err| return switch (err) {
            error.Invalid => .invalid,
            error.Unsupported => .unsupported,
        } };
    }
    if (same(property, "clip-path")) {
        if (clipPending(value) catch return .unsupported) |pending| return .{ .valid = pending };
    }
    if (same(property, "font-stretch")) return .{ .valid = fontStretchValue(value, null) catch |err| return switch (err) {
        error.Invalid => .invalid,
        error.Unsupported => .unsupported,
    } };
    if (containerInitial(property) != null) return .{ .valid = containerValue(property, value) catch |err| return switch (err) {
        error.Invalid => .invalid,
        error.Unsupported => .unsupported,
    } };
    if (word(property, "zoom border-shape") != null or cornerShapeArity(property) != null) {
        if (value.len > max_input or !std.unicode.utf8ValidateSlice(value)) return .unsupported;
        return .{ .valid = (if (same(property, "zoom")) zoomSpecified(value) else if (same(property, "border-shape")) borderShapeValue(value, null) else cornerShapeValue(property, value, null)) catch |err| return switch (err) {
            error.Invalid => .invalid,
            error.Unsupported => .unsupported,
        } };
    }
    if (gapRule(property) != null) return .{ .valid = gapRuleValue(property, value, null) catch |err| return switch (err) {
        error.Invalid => .invalid,
        error.Unsupported => .unsupported,
    } };

    if (word(property, "list-style list-style-type list-style-image content quotes font-variant font") != null) {
        if (value.len > max_input or !std.unicode.utf8ValidateSlice(value)) return .unsupported;
        const result = if (same(property, "list-style")) listMarkerShorthand(value) else if (same(property, "list-style-type")) markerTypeValue(value) else if (same(property, "list-style-image")) listMarkerImage(value, null) else if (same(property, "content")) cssContentValue(value, null) else if (same(property, "font")) fontShorthandValue(value) else if (same(property, "font-variant")) fontVariantValue(value) else quotePairs(value);
        return .{ .valid = result catch |err| return switch (err) {
            error.Invalid => .invalid,
            error.Unsupported => .unsupported,
        } };
    }
    if (gridPlacementName(property)) {
        if (value.len > max_input or !std.unicode.utf8ValidateSlice(value)) return .unsupported;
        return .{ .valid = gridPlacement(property, value, null) catch |err| return switch (err) {
            error.Invalid => .invalid,
            error.Unsupported => .unsupported,
        } };
    }

    const p = getProperty(property) orelse return .unsupported;
    const result = parse(p, value) catch |err| return switch (err) {
        error.Invalid => .invalid,
        error.Unsupported => .unsupported,
    };
    return .{ .valid = result };
}

fn expect(property: []const u8, input: []const u8, expected: []const u8) !void {
    const answer = specified(property, input);
    try std.testing.expectEqual(std.meta.Tag(Answer).valid, std.meta.activeTag(answer));
    try std.testing.expectEqualStrings(expected, answer.valid.slice());
    const restored = specified(property, answer.valid.slice());
    try std.testing.expectEqual(std.meta.Tag(Answer).valid, std.meta.activeTag(restored));
    try std.testing.expectEqualStrings(expected, restored.valid.slice());
}

test "specified flex CSSOM canonicalizes values without depending on render limits" {
    try expect("flex-direction", "CoLuMn-ReVeRsE", "column-reverse");
    try expect("flex-flow", "/* a */ wrap row", "wrap");
    try expect("flex-flow", "nowrap column", "column");
    try expect("flex", "none", "0 0 auto");
    try expect("flex", "auto 5.25", "5.25 1 auto");
    try expect("flex", "1 2 0", "1 2 0px");
    try expect("flex", "1 2 calc(10px + 50%)", "1 2 calc(50% + 10px)");
    try expect("flex-grow", "23.4e5", "2340000");
    try expect("flex-basis", "calc(2em + 3ex)", "calc(2em + 3ex)");
}

test "content alignment and display use independent canonical grammar" {
    try expect("align-items", "first baseline", "baseline");
    try expect("justify-items", "right legacy", "legacy right");
    try expect("align-self", "unsafe center", "unsafe center");
    try expect("place-items", "end end", "end");
    try expect("display", "flow-root inline list-item", "inline flow-root list-item");
    try expect("display", "run-in table", "run-in table");
    try expect("display", "ruby inline", "ruby");
    try expect("gap", "calc(10px + 20%) calc(20% + 10px)", "calc(20% + 10px)");
    try expect("inset", "auto 3px auto 3px", "auto 3px");
}

test "invalid and unrepresented values remain different, including typed calculations" {
    for ([_][]const u8{ "1 2 3", "1 auto 1", "2e3.4", "1 2 calc(0)" }) |s|
        try std.testing.expectEqual(std.meta.Tag(Answer).invalid, std.meta.activeTag(specified("flex", s)));
    try std.testing.expectEqual(std.meta.Tag(Answer).invalid, std.meta.activeTag(specified("flex-basis", "-2%")));
    try std.testing.expectEqual(std.meta.Tag(Answer).invalid, std.meta.activeTag(specified("display", "none flex")));
    try std.testing.expectEqual(std.meta.Tag(Answer).invalid, std.meta.activeTag(specified("row-gap", "calc(2px+50%)")));
    try std.testing.expectEqual(std.meta.Tag(Answer).unsupported, std.meta.activeTag(specified("row-gap", "min(2%, 1px)")));
    try std.testing.expectEqual(std.meta.Tag(Answer).unsupported, std.meta.activeTag(specified("order", "var(--index)")));
    try std.testing.expectEqual(std.meta.Tag(Answer).unsupported, std.meta.activeTag(specified("unknown-prop", "1")));
}

test "typed symbolic sign products serialize without evaluating relative inputs" {
    try expect("flex", "calc(10 + (sign(20cqw - 10px) * 5)) 1 1px", "calc(10 + (5 * sign(20cqw - 10px))) 1 1px");
    try expect("flex", "1 1 calc(10px + (sign(20cqw - 10px) * 5px))", "1 1 calc(10px + (5px * sign(20cqw - 10px)))");
    try expect("text-indent", "each-line hanging calc(2em + 3ex)", "calc(2em + 3ex) hanging each-line");
    try expect("font-variant-east-asian", "ruby full-width simplified", "simplified full-width ruby");
    try expect("text-wrap", "balance nowrap", "nowrap balance");
}

test "commas and signed outline lengths keep their own property grammar" {
    try expect("background-attachment", "fixed, local, scroll", "fixed, local, scroll");
    try expect("animation-play-state", "paused,running", "paused, running");
    try expect("outline-width", "medium", "medium");
    try expect("outline-offset", "calc(-2em + 1px)", "calc(-2em + 1px)");
    try std.testing.expectEqual(std.meta.Tag(Answer).invalid, std.meta.activeTag(specified("outline-width", "1%")));
    try std.testing.expectEqual(std.meta.Tag(Answer).invalid, std.meta.activeTag(specified("outline-offset", "calc(2px + 1%)")));
    try std.testing.expectEqual(std.meta.Tag(Answer).invalid, std.meta.activeTag(specified("tab-size", "calc(2px + 1% - 1%)")));
}

test "calc specified serialization preserves zero unit terms and normalizes absolute units" {
    try expect("width", "calc(2px + 0%)", "calc(0% + 2px)");
    try expect("width", "calc(2em - 2em + 0%)", "calc(0% + 0em)");
    try expect("width", "calc(1in + .5in)", "calc(144px)");
    try expect("width", "2in", "2in");
}

test "animation time lists, blending, opacity and snap pairs follow distinct grammars" {
    try expect("animation-delay", "-.25S, +0200ms", "-0.25s, 200ms");
    try expect("animation-duration", "auto, 0S, 2ms", "auto, 0s, 2ms");
    try expect("transition-duration", "0S, 2ms", "0s, 2ms");
    try expect("animation-iteration-count", "1.50, infinite", "1.5, infinite");
    try expect("background-blend-mode", "Multiply, LUMINOSITY", "multiply, luminosity");
    try expect("opacity", "-50%", "-0.5");
    try expect("scroll-snap-type", "both proximity", "both");
    try expect("scroll-snap-align", "start start", "start");
    try expect("object-fit", "scale-down cover", "cover scale-down");
    try std.testing.expect(specified("transition-duration", "-1ms") == .invalid);
    try std.testing.expect(specified("transition-duration", "initial, 1ms") == .invalid);
    try std.testing.expect(specified("animation-delay", "0") == .invalid);
    try expect("animation-delay", "calc(20ms + 20ms)", "calc(0.04s)");
    try std.testing.expect(specified("mix-blend-mode", "multiply, luminosity") == .invalid);
}

pub const LengthContext = struct {
    em: f64 = 16,
    rem: f64 = 16,
    viewport_width: f64 = 1280,
    viewport_height: f64 = 720,
    vertical_writing: bool = false,
    current_color: ?[]const u8 = null,
    filter_color_scheme: ?@import("color_scheme.zig").Scheme = null,
    container_width: ?f64 = null,
    transform_width: ?f64 = null,
    transform_height: ?f64 = null,
    sibling_index: ?u32 = null,
    sibling_count: ?u32 = null,
};

const Resolved = struct { px: f64 = 0, percent: ?f64 = null };

fn pxUnit(unit: Unit, ctx: LengthContext) Fault!f64 {
    return switch (unit) {
        .px => 1,
        .cm => 96.0 / 2.54,
        .mm => 96.0 / 25.4,
        .q => 96.0 / 101.6,
        .in => 96,
        .pt => 96.0 / 72.0,
        .pc => 16,
        .em => ctx.em,
        .rem => ctx.rem,
        .vw => ctx.viewport_width / 100,
        .cqw => (ctx.container_width orelse return error.Unsupported) / 100,
        .vh => ctx.viewport_height / 100,
        .vmin => @min(ctx.viewport_width, ctx.viewport_height) / 100,
        .vmax => @max(ctx.viewport_width, ctx.viewport_height) / 100,
        else => error.Unsupported,
    };
}

fn resolveExpr(e: Expr, ctx: LengthContext, percent_base: ?f64, depth: u8) Fault!Resolved {
    if (depth > 6 or e.tag != .length_percent) return error.Unsupported;
    var result: Resolved = .{ .percent = if (e.had_percent) 0 else null };
    for (e.coeff, 0..) |coef, i| {
        if (coef == 0) continue;
        const unit: Unit = @fromBackingInt(@intCast(i));
        if (unit == .percent) result.percent = coef else result.px += coef * try pxUnit(unit, ctx);
    }
    for (e.symbols[0..e.symbol_count]) |part| {
        if (part.coefficient == 0) continue;
        const coef = part.coefficient * try resolveSymbol(part, ctx, percent_base, depth + 1);
        if (part.unit == .percent) result.percent = (result.percent orelse 0) + coef else result.px += coef * try pxUnit(part.unit, ctx);
    }
    if (percent_base) |base| {
        result.px += (result.percent orelse 0) * base / 100;
        result.percent = null;
    }
    if (!std.math.isFinite(result.px)) return error.Unsupported;
    return result;
}

fn resolveSymbol(term: Symbol, ctx: LengthContext, base: ?f64, depth: u8) Fault!f64 {
    return switch (term.source) {
        .math_function => evaluateExtended(term.argument.slice(), term.operation_unit orelse return error.Unsupported, ctx, base, depth),
        .sign => evaluateSign(term.argument.slice(), ctx, base, depth),
        .sibling_index, .sibling_count => blk: {
            if (ctx.sibling_index) |index| if (index == 0 or (ctx.sibling_count != null and index > ctx.sibling_count.?)) return error.Unsupported;
            const value = (if (term.source == .sibling_index) ctx.sibling_index else ctx.sibling_count) orelse return error.Unsupported;
            if (value == 0) return error.Unsupported;
            break :blk @floatFromInt(value);
        },
    };
}

fn evaluateExtended(raw: []const u8, unit: Unit, ctx: LengthContext, base: ?f64, depth: u8) Fault!f64 {
    if (depth > 6) return error.Unsupported;
    var p: Calc = .{ .raw = raw, .dimensional = .function_argument, .math_context = ctx, .math_base = base, .math_depth = depth };
    const expr = try p.primary();
    _ = try p.white();
    if (p.pos != raw.len or expr.symbol_count != 0 or expr.first_unit != unit or @popCount(expr.used_units) != 1)
        return error.Unsupported;
    return expr.coeff[@backingInt(unit)];
}

fn evaluateSign(raw: []const u8, ctx: LengthContext, base: ?f64, depth: u8) Fault!f64 {
    if (depth > 6) return error.Unsupported;
    var parser: Calc = .{ .raw = raw, .dimensional = .sign_argument };
    _ = try parser.white();
    const e = try parser.sum();
    _ = try parser.white();
    if (parser.pos != raw.len) return error.Unsupported;
    const magnitude = if (e.tag == .number)
        try resolveNumber(e, ctx, base, depth + 1)
    else if (e.tag == .angle)
        try angleQuantity(e, ctx)
    else m: {
        const parts = try resolveExpr(e, ctx, base, depth + 1);
        if (parts.percent) |p| {
            if (parts.px != 0) return error.Unsupported;
            break :m p;
        }
        break :m parts.px;
    };
    return if (magnitude == 0) 0 else if (magnitude < 0) -1 else 1;
}

fn resolveNumber(e: Expr, ctx: LengthContext, base: ?f64, depth: u8) Fault!f64 {
    if (e.tag != .number) return error.Invalid;
    var result = e.coeff[0];
    for (e.symbols[0..e.symbol_count]) |part| {
        if (part.coefficient != 0) result += part.coefficient * try resolveSymbol(part, ctx, base, depth + 1);
    }
    return result;
}

pub fn computedSpacing(raw: []const u8, c: LengthContext, letter: bool) Fault!Serial {
    if (same(raw, "normal")) return one(if (letter) "normal" else "0px");
    const closed = try finishTransformMath(raw);
    const resolved = try resolveLength(closed.slice(), c, false, null);
    return if (letter and same(resolved.slice(), "0px")) one("normal") else resolved;
}

pub fn resolveLength(raw: []const u8, ctx: LengthContext, nonnegative: bool, percent_base: ?f64) Fault!Serial {
    const math = try calc(raw);
    const e = math orelse atom(raw) orelse return error.Unsupported;
    if (e.tag == .number) return if (math == null and e.coeff[0] == 0) one("0px") else error.Invalid;
    if (math == null and nonnegative and e.coeff[@backingInt(e.first_unit)] < 0) return error.Invalid;
    const r = try resolveExpr(e, ctx, percent_base, 0);
    var out: Serial = .{};
    if (r.percent) |percent| {
        if (r.px == 0) {
            try out.num(if (nonnegative) @max(0, percent) else percent);
            try out.add("%");
        } else {
            try out.add("calc(");
            try out.num(percent);
            try out.add(if (r.px < 0) "% - " else "% + ");
            try out.num(@abs(r.px));
            try out.add("px)");
        }
    } else {
        try out.num(if (nonnegative) @max(0, r.px) else r.px);
        try out.add("px");
    }
    return out;
}

/// Resolve length/percentage line heights at the declaration's font size.
/// A unitless multiplier stays a number for inheritance by a smaller/larger child.
pub fn computedLineHeight(raw: []const u8, ctx: LengthContext) Fault!Serial {
    if (same(raw, "normal")) return one("normal");
    var parsed = try calc(raw);
    if (parsed == null) for ([_][]const u8{ "min", "max", "clamp" }) |function| {
        if (trackFunction(raw, function) == null) continue;
        var p: Calc = .{ .raw = raw };
        parsed = try p.primary();
        _ = try p.white();
        if (p.pos != raw.len) return error.Invalid;
        break;
    };
    const e = parsed orelse atom(raw) orelse return error.Unsupported;
    if (e.tag == .number) {
        const n = try resolveNumber(e, ctx, null, 0);
        if (parsed == null and n < 0) return error.Invalid;
        var out: Serial = .{};
        try out.num(@max(0, n));
        return out;
    }
    if (e.tag != .length_percent) return error.Invalid;
    if (parsed == null and e.coeff[@backingInt(e.first_unit)] < 0) return error.Invalid;
    const percent_mask = @as(u64, 1) << @backingInt(Unit.percent);
    const has_nonpercentage_symbol = for (e.symbols[0..e.symbol_count]) |term| {
        if (term.unit != .percent) break true;
    } else false;
    const px = if (e.had_percent and e.used_units & ~percent_mask == 0 and !has_nonpercentage_symbol) blk: {
        // Chromium CSSOM currently takes an integer-percent representation
        // for pure percentages but preserves fraction when mixed with a
        // length term (even 0px); this distinction is not a layout rule.
        const r = try resolveExpr(e, ctx, null, 0);
        break :blk @trunc(r.percent orelse 0) * ctx.em / 100;
    } else (try resolveExpr(e, ctx, ctx.em, 0)).px;
    var out: Serial = .{};
    try out.num(@max(0, px));
    try out.add("px");
    return out;
}

// Zoom's percentages normalize to a factor, but sign() operands
// use their own typed dimension under the same witnessed context.
pub fn computedZoomFactor(raw: []const u8, ctx: LengthContext) Fault!f64 {
    if (try calc(raw)) |e| {
        if (e.tag == .number) return resolveNumber(e, ctx, null, 0);
        if (e.used_units != (@as(u64, 1) << @backingInt(Unit.percent))) return error.Invalid;
        const resolved = try resolveExpr(e, ctx, null, 0);
        return (resolved.percent orelse 0) / 100;
    }
    return alphaNumeric(raw, 0);
}

pub fn computedTabSize(raw: []const u8, ctx: LengthContext) Fault!Serial {
    _ = try numberOrLength(raw, "tab-size");
    if (try calc(raw)) |e| {
        if (e.tag != .number) return resolveLength(raw, ctx, true, null);
        var out: Serial = .{};
        try out.num(@max(0, try resolveNumber(e, ctx, null, 0)));
        return out;
    }
    if (number(raw)) |n| {
        var out: Serial = .{};
        try out.num(n);
        return out;
    }
    return resolveLength(raw, ctx, true, null);
}

pub fn computedFlex(raw: []const u8, ctx: LengthContext) Fault!Serial {
    var input: [8][]const u8 = undefined;
    const canonical = try flex(try valueTokens(raw, &input));
    var components: [3][]const u8 = undefined;
    const list = try valueTokens(canonical.slice(), &components);
    if (list.len != 3) return error.Unsupported;
    var out: Serial = .{};
    for (list[0..2]) |factor_raw| {
        try out.num(@max(0, try numeric(factor_raw, ctx)));
        try out.add(" ");
    }
    if (word(list[2], "auto content min-content max-content fit-content stretch stretch-fit contain")) |keyword| {
        try out.add(keyword);
    } else {
        try out.add((try resolveLength(list[2], ctx, true, null)).slice());
    }
    return out;
}

pub fn computedMaxSize(name: []const u8, raw: []const u8, ctx: LengthContext) Fault!Serial {
    const canonical = try lengthFit(.{ .name = name, .kind = .length_fit }, raw);
    const value = canonical.slice();
    if (word(value, "none min-content max-content fit-content stretch -webkit-fill-available -moz-available")) |keyword| return one(keyword);
    if (trackFunction(value, "fit-content")) |body| {
        var result = try one("fit-content(");
        try result.add((try resolveLength(body, ctx, true, null)).slice());
        try result.add(")");
        return result;
    }
    return resolveLength(value, ctx, true, null);
}

pub fn signedContextFactor(raw: []const u8, ctx: LengthContext) Fault!f64 {
    return evaluateSign(raw, ctx, null, 0);
}

pub fn numeric(raw: []const u8, ctx: LengthContext) Fault!f64 {
    if (try calc(raw)) |e| return resolveNumber(e, ctx, null, 0);
    for ([_][]const u8{ "min", "max", "clamp", "round" }) |f| {
        if (trackFunction(raw, f) == null) continue;
        var p: Calc = .{ .raw = raw };
        const e = try p.primary();
        _ = try p.white();
        if (p.pos != raw.len) return error.Invalid;
        return resolveNumber(e, ctx, null, 0);
    }
    return number(raw) orelse error.Unsupported;
}
pub fn startsNumericMath(raw: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(raw, "calc(") or MathOp.starts(raw) != null;
}

pub fn integerMath(raw: []const u8, ctx: LengthContext) Fault!f64 {
    if (!std.ascii.startsWithIgnoreCase(raw, "calc(")) return numeric(raw, ctx);
    var p: Calc = .{ .raw = raw, .pos = 5, .integer_nonfinite = true };
    const e = try p.grouped();
    _ = try p.white();
    if (p.pos != raw.len) return error.Invalid;
    const n = try resolveNumber(e, ctx, null, 0);
    return if (std.math.isNan(n)) 0 else n;
}

pub fn alphaNumeric(raw: []const u8, depth: u8) Fault!f64 {
    if (depth > 5) return error.Unsupported;
    if (try calc(raw)) |e| {
        if (e.symbol_count != 0) return error.Unsupported;
        if (e.tag == .number) return e.coeff[0];
        if (e.used_units != (@as(u64, 1) << @backingInt(Unit.percent))) return error.Invalid;
        return e.coeff[@backingInt(Unit.percent)] / 100;
    }
    if (std.mem.indexOfScalar(u8, raw, '(')) |open| {
        if (!std.mem.endsWith(u8, raw, ")")) return error.Unsupported;
        const name = word(raw[0..open], "min max clamp") orelse return error.Unsupported;
        var args = std.mem.splitScalar(u8, raw[open + 1 .. raw.len - 1], ',');
        var values: [16]f64 = undefined;
        var n: usize = 0;
        var percent: ?bool = null;
        while (args.next()) |arg| {
            if (n == values.len) return error.Unsupported;
            const token = std.mem.trim(u8, arg, " \r\n\t\x0c");
            if (deferred(token)) return error.Unsupported;
            const this_percent = std.mem.endsWith(u8, token, "%");
            if (percent) |p| {
                if (p != this_percent) return error.Invalid;
            } else percent = this_percent;
            values[n] = try alphaNumeric(token, depth + 1);
            n += 1;
        }
        if (same(name, "clamp")) {
            if (n != 3) return error.Invalid;
            return @max(values[0], @min(values[1], values[2]));
        }
        var result = values[0];
        for (values[1..n]) |v| result = if (same(name, "min")) @min(result, v) else @max(result, v);
        return result;
    }
    const result = try opacity(raw);
    return number(result.slice()) orelse error.Unsupported;
}

test "multicol dimensions parse by type and serialize shorthand components canonically" {
    try expect("columns", "4 2em / 10rem", "2em 4 / 10rem");
    try expect("columns", "auto / 0", "auto / 0px");
    try expect("columns", "auto auto", "auto");
    try expect("columns", "10px 3/24em", "10px 3 / 24em");
    try expect("column-rule-width", "THICK", "thick");
    try expect("contain-intrinsic-size", "auto 7px auto 7px", "auto 7px");
    try expect("contain-intrinsic-size", "2em auto none", "2em auto none");
    try expect("contain", "paint style inline-size", "inline-size style paint");
    try expect("grid-auto-flow", "dense column", "column dense");
    try expect("page", "Chapter_12", "Chapter_12");
    for ([_]struct { []const u8, []const u8 }{
        .{ "columns", "auto 3 / 20%" },
        .{ "columns", "auto 3 /" },
        .{ "columns", "3 5" },
        .{ "columns", "auto 5px 3" },
        .{ "contain", "inline-size size" },
        .{ "contain", "layout layout" },
        .{ "contain-intrinsic-width", "auto 20%" },
        .{ "shape-margin", "normal" },
        .{ "flex-line-count", "auto" },
        .{ "page", "-01name" },
    }) |bad| try std.testing.expectEqual(.invalid, std.meta.activeTag(specified(bad[0], bad[1])));
}

test "physical border radii compact independent sides without conflating axes" {
    try expect("border-radius", "1px 2px 1px 2px/1px 2px", "1px 2px");
    try expect("border-radius", "1px 2px /* axis */ /calc(10px + 2em) 5%", "1px 2px / calc(2em + 10px) 5%");
    try expect("border-top-left-radius", "8px 8px", "8px");
    try std.testing.expect(specified("border-top-left-radius", "8px / 4px") == .invalid);
    try std.testing.expect(specified("border-radius", "8px / 4px / 6px") == .invalid);
}

test "border-image optional fill is directional grammar, not a generic token" {
    try expect("border-image-slice", "FILL 5% 3 5% 3", "5% 3 fill");
    try expect("border-image-outset", "2 1em 3 1em", "2 1em 3");
    try expect("border-image-width", "auto 1em auto 1em", "auto 1em");
    try expect("border-image-repeat", "ROUND round", "round");
    try std.testing.expect(specified("border-image-width", "-2") == .invalid);
    try std.testing.expect(specified("border-image-outset", "2%") == .invalid);
    try std.testing.expect(specified("border-image-slice", "2 fill 1") == .invalid);
    try std.testing.expect(specified("border-image-slice", "fill fill") == .invalid);
}

test "font adjustment and preferred color-scheme parsing preserve complete semantics" {
    try expect("font-size-adjust", "ex-height from-font", "from-font");
    try expect("font-size-adjust", "CAP-HEIGHT calc(0.5 + 1)", "cap-height calc(1.5)");
    try expect("color-scheme", "only dark BrandScheme", "dark BrandScheme only");
    try expect("ruby-overhang", "none", "spaces");
    try std.testing.expect(specified("color-scheme", "dark only light") == .invalid);
    try std.testing.expect(specified("font-size-adjust", "1.5em") == .invalid);
    const ctx: LengthContext = .{ .em = 12 };
    const outset = try computedBorderImageOrFontAdjust("border-image-outset", "2 1.5em", ctx);
    try std.testing.expectEqualStrings("2 18px", outset.slice());
    const adjustment = try computedBorderImageOrFontAdjust("font-size-adjust", "cap-height calc(0.5 + 1)", ctx);
    try std.testing.expectEqualStrings("cap-height 1.5", adjustment.slice());
}

test "ordered independent CSSOM grammars normalize only equivalent forms" {
    try expect("grid-template-areas", "\"area ...\" \"area .\"", "\"area .\" \"area .\"");
    try std.testing.expect(specified("grid-template-areas", "\"x x\" \"x .\"") == .invalid);
    try expect("overflow-clip-margin", "calc(20px - 10px) border-box", "border-box calc(10px)");
    try expect("animation-name", "\"a b\", \"none\", zoom", "a\\ b, \"none\", zoom");
    try expect("animation-name", "a\\ b, \"none\", zoom", "a\\ b, \"none\", zoom");
    try std.testing.expect(specified("animation-name", "foo,") == .invalid);
    try expect("transition-timing-function", "linear(0, 0.5, 1), steps(2, jump-end)", "linear(0 0%, 0.5 50%, 1 100%), steps(2)");
    try std.testing.expect(specified("transition-timing-function", "steps(1, jump-none)") == .invalid);
    try expect("animation-range-start", "exit 10%, cover 0%", "exit 10%, cover");
    try expect("white-space", "preserve nowrap", "pre");
    try expect("white-space-trim", "discard-inner discard-before", "discard-before discard-inner");
}

test "physical borders serialize edges and default-free canonical shorthand" {
    try expect("border-width", "1px 2em 1px 2em", "1px 2em");
    try expect("border-color", "#f00 #0f0 #f00", "rgb(255, 0, 0) rgb(0, 255, 0)");
    try expect("border-left", "CURRENTCOLOR double medium", "double");
    try expect("border-right", "red none thin", "thin red");
    try std.testing.expect(specified("border", "medium none currentcolor") == .unsupported);
    try std.testing.expect(specified("border-bottom-style", "none solid") == .invalid);
    try std.testing.expect(specified("border-top-width", "10%") == .invalid);
    try std.testing.expect(specified("border-left-extra", "5px") == .unsupported);
}

test "physical scroll edges distinguish relative padding from absolute margin" {
    try expect("scroll-padding", "auto 2em auto 2em", "auto 2em");
    try expect("scroll-padding-bottom", "calc(10px + 40%)", "calc(40% + 10px)");
    try expect("scroll-margin", "0px -2px 0px -2px", "0px -2px");
    try std.testing.expect(specified("scroll-margin-bottom", "calc(0% + 10px)") == .invalid);
    try std.testing.expect(specified("scroll-padding-left", "-1px") == .invalid);
    try std.testing.expect(specified("scroll-padding-right", "calc(50% - 20px)") == .valid);
    try std.testing.expect(specified("scroll-padding", "var(--space)") == .unsupported);
}

test "specified glyph names, hyphenation strings and rectangular clipping are typed" {
    try expect("font-variant-alternates", "swash(Fancy) historical-forms stylistic(caps) annotation(Art)", "stylistic(caps) historical-forms swash(Fancy) annotation(Art)");
    try expect("font-variant-alternates", "styleset(Name,Other)", "styleset(Name, Other)");
    try std.testing.expect(specified("font-variant-alternates", "swash(Fancy, Other)") == .invalid);
    try std.testing.expect(specified("font-variant-alternates", "swash(Fancy) swash(Other)") == .invalid);
    try expect("hyphenate-character", "\"\\1400\"", "\"᐀\"");
    try expect("hyphenate-character", "'a b'", "\"a b\"");
    try expect("clip", "rect(0 -2px auto 3em)", "rect(0px, -2px, auto, 3em)");
    try std.testing.expect(specified("clip", "rect(0,-2px auto,3em)") == .invalid);
    try std.testing.expect(specified("clip", "rect(0,3%,auto,0)") == .invalid);
}

test "typed scrollbar, accent colors and text decoration composition" {
    try expect("scrollbar-color", "currentcolor rgb(10 20 30)", "currentcolor rgb(10, 20, 30)");
    try expect("accent-color", "#ff0", "rgb(255, 255, 0)");
    try expect("text-decoration", "red blink underline 2px dotted", "underline blink 2px dotted red");
    try expect("text-decoration", "auto currentcolor solid none", "none");
    try std.testing.expect(specified("text-decoration", "overline blue underline") == .invalid);
    try expect("anchor-scope", "--Mixed,--other", "--Mixed, --other");
    try std.testing.expect(specified("anchor-name", "all") == .invalid);
}

test "grid declaration tracks distinguish fixed repeat and intrinsic lists from painted layout" {
    try expect("grid-template-columns", "[named] repeat(auto-fill, minmax(16px, 1fr))", "[named] repeat(auto-fill, minmax(16px, 1fr))");
    try expect("grid-template", "[lead] 'a a' auto [mid] [mid2] 'b b' 1em / 1fr 1fr", "[lead] \"a a\" [mid mid2] \"b b\" 1em / 1fr 1fr");
    try expect("grid", "none / dense auto-flow 10px", "none / auto-flow dense 10px");
    try std.testing.expect(specified("grid-template-rows", "repeat(auto-fill, minmax(1fr, 10px))") == .invalid);
    try std.testing.expect(specified("grid-template", "[] [] 'a'") == .invalid);
    try std.testing.expect(specified("grid-template", "'a a' 'a b'") == .invalid);
    try std.testing.expect(specified("grid-auto-rows", "[named] 1em") == .invalid);
    try expect("grid-template-columns", "subgrid [a] [] repeat(auto-fill, [b]) [c]", "subgrid [a] [] repeat(auto-fill, [b]) [c]");
    try std.testing.expect(specified("grid-template-columns", "subgrid repeat(auto-fit, [a])") == .invalid);
    try std.testing.expect(specified("grid-template-rows", "subgrid repeat(auto-fill, [a]) repeat(auto-fill, [b])") == .invalid);
    try std.testing.expectError(error.Unsupported, gridTrackValue("grid-template-columns", "subgrid [a]", .{}));
}

test "CSSOM motion paths, segmented curves and dimensional math remain typed" {
    try expect("offset", "left bottom ray(closest-corner 0rad) auto 30deg 10px / right bottom", "left bottom ray(0rad closest-corner) 10px auto 30deg / right bottom");
    try expect("shape-outside", "shape(from top left, curve by 20% 20em with 10.3% 30px from origin / 12pt 5.4% from start)", "shape(from left top, curve by 20% 20em with 10.3% 30px from origin / 12pt 5.4%)");
    try expect("font-style", "oblique calc(30deg + (sign(2cqw - 10px) * 5deg))", "oblique calc(30deg + (5deg * sign(2cqw - 10px)))");
    try expect("transition-delay", "calc(-2 * (500ms + 1s)), 500ms", "calc(-3s), 500ms");
    try std.testing.expect(specified("offset", "ray(closest-corner 0deg) reverse 50px 20deg") == .invalid);
    try std.testing.expect(specified("clip-path", "shape(from 0px 0px, hline by left)") == .invalid);
    try std.testing.expect(specified("transition-delay", "calc(3s * 1s)") == .invalid);
    try std.testing.expect(specified("width", "calc(5s)") == .invalid);
}

test "shortest serialization preserves grammar-specific distinctions" {
    try expect("counter-set", "chapter -2 alpha", "chapter -2 alpha 0");
    try expect("flex-flow", "column wrap-reverse balance", "column wrap-reverse balance");
    try expect("margin-trim", "block-end block-start", "block");
    try expect("border-spacing", "5px 5px", "5px");
    try std.testing.expect(specified("flex-flow", "wrap row balance") == .invalid);
    try std.testing.expect(specified("view-transition-class", "a none") == .invalid);
    try std.testing.expect(specified("border-spacing", "10%") == .invalid);
}

test "tree counting is symbolic until a reviewed target's sibling context is available" {
    try expect("z-index", "calc(sibling-index())", "sibling-index()");
    try expect("scale", "calc(0.5 * sibling-count())", "calc(0.5 * sibling-count())");
    try expect("rotate", "calc(sibling-index() * 2rad * pi)", "calc(360deg * sibling-index())");
    try expect("text-size-adjust", "calc(10% * sibling-index( ))", "calc(10% * sibling-index())");
    try std.testing.expect(specified("rotate", "calc(1px * sibling-index())") == .invalid);
    try std.testing.expect(specified("z-index", "sibling-index(100px)") == .invalid);
    try std.testing.expectError(error.Unsupported, resolveLength("calc(10% * sibling-index())", .{}, false, null));
    try std.testing.expectError(error.Unsupported, resolveLength("calc(10% * sibling-index())", .{ .sibling_index = 4, .sibling_count = 3 }, false, null));
    const output = try resolveLength("calc(10% * sibling-index())", .{ .sibling_index = 3 }, false, null);
    try std.testing.expectEqualStrings("30%", output.slice());
}

test "calculation type inference rejects inverse lengths without inventing their values" {
    try std.testing.expectEqual(@as(MathType, .{ -1, 0, 0, 0, 0, 0 }), try LengthTypeCheck.check("calc(1 / max(2px, 2em))"));
    try std.testing.expectEqual(length_type, try LengthTypeCheck.check("calc(1 / 2px * 3px * 4px)"));
    try std.testing.expect(specified("width", "calc(1 / 2px)") == .invalid);
    try std.testing.expect(specified("width", "calc(1 / 2px * 3px * 4px)") == .unsupported);
    try std.testing.expect(specified("width", "calc(1 / var(--x))") == .unsupported);
}
test "scalar math normalizes only computed stages that have a real context" {
    try std.testing.expectEqual(@as(f64, -2), try numeric("min(-2, max(3, 4))", .{}));
    try std.testing.expectEqual(@as(f64, -4), try numeric("round(down, -3.5)", .{}));
    try std.testing.expectEqual(@as(f64, -3), try numeric("round(to-zero, -3.5)", .{}));
    try std.testing.expectEqual(@as(f64, -3), try numeric("round(nearest, -3.5)", .{}));
    try std.testing.expectEqual(@as(f64, 4), try numeric("round(up, calc(7/2))", .{}));
    try std.testing.expectError(error.Invalid, numeric("min(1, 2px)", .{}));
    try std.testing.expectError(error.Unsupported, numeric("min(1px, 2em)", .{}));
    try std.testing.expectEqual(@as(f64, 0), try integerMath("calc( NaN )", .{}));
}
test "anchor fallback grammar keeps ordered tactic lists and rejects mixed groups" {
    try expect("position-try", "most-height flip-y, --Foo", "most-height flip-y, --Foo");
    try expect("position-try-fallbacks", "flip-inline --Foo, top left", "--Foo flip-inline, left top");
    try std.testing.expect(specified("position-try-fallbacks", "flip-inline --Foo flip-start") == .invalid);
    try std.testing.expect(specified("position-try-fallbacks", "block-start inline-start") == .unsupported);
    try std.testing.expect(specified("position-try-fallbacks", "none, flip-y") == .invalid);
}
test "nested HDR metadata weights normalize separately before mixing" {
    const mix = "dynamic-range-limit-mix(dynamic-range-limit-mix(standard 20%, no-limit 30%) 25%, constrained 25%)";
    try expect("dynamic-range-limit", mix, mix);
    const v = try dynamicRangeLimit(mix, .{});
    try std.testing.expectEqualStrings("dynamic-range-limit-mix(standard 20%, constrained 50%, no-limit 30%)", v.slice());
    try std.testing.expect(specified("dynamic-range-limit", "dynamic-range-limit-mix(standard 0%, no-limit 0%)") == .invalid);
}

test "image value coordinates resolve without flattening color-stop order" {
    try expect("background-image", "radial-gradient(at bottom 10% right 20%, red, blue)", "radial-gradient(at right 20% bottom 10%, red, blue)");
    const computed_radial = try computedImage("radial-gradient(at bottom 10% right 20%, red, blue)", .{ .em = 40 });
    try std.testing.expectEqualStrings("radial-gradient(at 80% 90%, rgb(255, 0, 0), rgb(0, 0, 255))", computed_radial.slice());
    const hint = try computedImage("linear-gradient(45deg, red 0% 1em, 50%, blue 75%)", .{ .em = 40 });
    try std.testing.expectEqualStrings("linear-gradient(45deg, rgb(255, 0, 0) 0%, rgb(255, 0, 0) 40px, 50%, rgb(0, 0, 255) 75%)", hint.slice());
    try std.testing.expect(specified("background-image", "radial-gradient(at top 2px, red, blue)") == .invalid);
    try std.testing.expect(specified("background-image", "image(red, blue)") == .invalid);
    try std.testing.expect(specified("background-image", "url(unmodeled)") == .unsupported);
}

test "angular percentage hint applies to conic stops, not angles or ordinary lengths" {
    try expect("background-image", "conic-gradient(red calc(90deg + 50%), blue)", "conic-gradient(red calc(50% + 90deg), blue)");
    try expect("background-image", "conic-gradient(red, calc(100% - 45deg), blue)", "conic-gradient(red, calc(100% - 45deg), blue)");
    try std.testing.expect(specified("background-image", "conic-gradient(from calc(50% + 30deg), red, blue)") == .invalid);
    try std.testing.expect(specified("background-image", "linear-gradient(red calc(50% + 30deg), blue)") == .invalid);
}

test "filter lists keep CSS token order and refuse unresolved URI computation" {
    try expect("filter", "BLUR(0)/*gap*/opacity(260%)brightness(3)", "blur(0px) opacity(100%) brightness(3)");
    try expect("backdrop-filter", "url('#local')drop-shadow(0 1px red)", "url(\"#local\") drop-shadow(red 0px 1px)");
    try std.testing.expect(specified("filter", "blur(-1px)") == .invalid);
    try std.testing.expect(specified("filter", "drop-shadow(0 0 -2px)") == .invalid);
    try std.testing.expect(specified("filter", "none blur(0)") == .invalid);
    try std.testing.expectError(error.Unsupported, filterValue("url(shadow.svg#local)", .{}));
    try std.testing.expectError(error.Unsupported, filterValue("url(https://example.com/../asset.svg#local)", .{}));
}

test "authored transform grammar distinguishes typed slots and alias compatibility" {
    try expect("transform", "TranslateX(10%)/*space*/SCALE(150%, -3) rotateX(calc(1turn))", "translateX(10%) scale(1.5, -3) rotateX(calc(360deg))");
    try expect("-webkit-transform", "perspective(25)", "perspective(25px)");
    try expect("-webkit-transform", "inherit", "inherit");
    try std.testing.expect(specified("transform", "perspective(25)") == .invalid);
    try std.testing.expect(specified("transform", "translateZ(10%)") == .invalid);
    try std.testing.expect(specified("transform", "rotate3d(0, 0, 1deg, 90deg)") == .invalid);
}

test "grid placement validates adjacent span operands and expands shorthand defaults" {
    try expect("grid-column", "9 name / name 3 span", "9 name / span 3 name");
    try expect("grid-row", "span 1 Étage", "span Étage");
    try expect("grid-area", "auto / i / auto / i", "auto / i");
    try expect("grid-area", "i / auto / i / auto", "i / auto");
    try expect("grid-column", "\\31st / \\31 st", "\\31 st");
    try expect("grid-row-start", "span calc(-2)", "span calc(-2)");
    for ([_][]const u8{ "alpha span 2", "2 span alpha", "0", "span -1", "auto /", "auto 1" }) |raw|
        try std.testing.expect(specified("grid-column", raw) == .invalid);
    const c: LengthContext = .{ .container_width = 100, .sibling_index = 1, .sibling_count = 2 };
    try std.testing.expectEqualStrings("span 1", (try gridPlacement("grid-row-start", "span calc(sibling-index() - 2)", c)).slice());
    try std.testing.expectEqualStrings("5 marker", (try gridPlacement("grid-row-start", "calc(10 + (sign(2cqw - 10px) * 5)) marker", c)).slice());
}

test "generated content preserves quote pairs, typed counters and separate alternative text" {
    try expect("content", "'part' counters(\u{0391}, '.', DeCiMal) / counter(label)", "\"part\" counters(\u{0391}, \".\") / counter(label)");
    try expect("content", "counter(counter-name, symbols(symbolic 'α' 'β'))", "counter(counter-name, symbols(\"α\" \"β\"))");
    try expect("content", "open-quote 'word' close-quote / 'spoken'", "open-quote \"word\" close-quote / \"spoken\"");
    try expect("quotes", "'«' '»' \"‘\" \"’\"", "\"«\" \"»\" \"‘\" \"’\"");
    try expect("list-style-type", "symbols(numeric 'zero' 'one')", "symbols(numeric \"zero\" \"one\")");
    try expect("list-style", "symbols(cyclic 'a') inside", "inside symbols(cyclic \"a\")");
    try expect("text-overflow", "'marker string'", "\"marker string\"");
    for ([_][]const u8{ "counter()", "counters(id)", "\"spoken\" / close-quote", "\"spoken\" /", "counter(id, symbols(numeric 'zero'))" }) |raw|
        try std.testing.expect(specified("content", raw) == .invalid);
    try std.testing.expect(specified("quotes", "'a' 'b' 'c'") == .invalid);
}

test "font variants keep mutually exclusive groups and outline shorthand follows pinned CSSOM order" {
    try expect("font-variant", "super tabular-nums historical-forms no-contextual small-caps", "no-contextual small-caps historical-forms tabular-nums super");
    try expect("font", "small-caps italic bold 18px/1.5 serif", "italic small-caps bold 18px / 1.5 serif");
    try expect("outline", "4px dotted rgba(10, 20, 30, .4)", "rgba(10, 20, 30, 0.4) dotted 4px");
    try std.testing.expect(specified("font-variant", "small-caps normal") == .invalid);
    try std.testing.expect(specified("font", "small-caps small-caps medium/normal sans-serif") == .invalid);
}

test "gap-decorations typed list boundaries and CSSOM normalized defaults" {
    try expect("rule", "currentcolor none", "medium");
    try expect("rule", "repeat(3, RED solid 7px), dotted", "repeat(3, 7px solid red), dotted");
    try expect("row-rule-width", "repeat(calc(2 + 3), min(7px, 8px))", "repeat(calc(5), calc(7px))");
    try expect("rule-inset", "4% / 5px 6px", "4% 4% / 5px 6px");
    try expect("rule-inset", "3px 3px / 3px 3px", "3px");
    try std.testing.expect(specified("rule-width", "repeat(auto, thin), repeat(auto, 5px)") == .invalid);
    try std.testing.expect(specified("rule-style", "repeat(1, repeat(2, solid))") == .invalid);
    try std.testing.expect(specified("rule-width", "repeat(2.0, thin)") == .invalid);
    try std.testing.expect(specified("rule-width", "repeat(2, calc(5% + 1px))") == .invalid);
    try std.testing.expect(specified("rule", "1px solid var(--unresolved)") == .unsupported);
}

test "new geometry and zoom declarations preserve typed syntax" {
    try expect("border-shape", "circle() border-box inset(3px) padding-box", "circle() inset(3px)");
    try std.testing.expect(specified("border-shape", "circle() half-border-box circle() half-border-box") == .unsupported);
    try expect("corner-shape", "round scoop round scoop", "round scoop");
    try expect("corner-shape", "bevel superellipse(.25) squircle round", "bevel superellipse(0.25) squircle round");
    try expect("corner-inline-end-shape", "Superellipse( calc(2 + 3) )", "superellipse(calc(5))");
    try expect("zoom", "125%", "125%");
    try std.testing.expect(specified("border-shape", "circle() circle() circle()") == .invalid);
    try std.testing.expect(specified("corner-top-left-shape", "bevel notch") == .invalid);
    try std.testing.expect(specified("zoom", "-0.5") == .invalid);
}

test "overscroll serializes explicit axes without accepting mixed global keywords" {
    try expect("overscroll-behavior", "contain CONTAIN", "contain");
    try expect("overscroll-behavior", "chain /*a*/ AUTO", "chain auto");
    try expect("overscroll-behavior-inline", "CHAIN", "chain");
    try expect("overscroll-behavior-block", "revert-layer", "revert-layer");
    for ([_][]const u8{ "none initial", "contain none auto", "contain, none", "3px" }) |value|
        try std.testing.expect(specified("overscroll-behavior", value) == .invalid);
    try std.testing.expect(specified("overscroll-behavior-inline", "contain none") == .invalid);
}
