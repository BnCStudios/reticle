const std = @import("std");
const datetime_hosts = @import("datetime_hosts.zig");
const stages = @import("container_frame_stage.zig");
const collector = @import("container_collector.zig");
const dom = @import("dom");
const cascade = @import("cascade");
const layout = @import("layout");
const viewport_media = @import("media.zig");
const integrity = @import("integrity.zig");
const certified = @import("certified.zig");
const positioned = @import("positioned.zig");
const svg_shapes = @import("svg_symbols.zig");
const grouped_controls = @import("button_group.zig");
const fixed_row = @import("fixed_intrinsic_row.zig");
const sticky = @import("sticky.zig");
pub const Certification = certified.Receipt;
pub const AhemRegistration = @import("ahem_resource.zig").Registration;
const ahem_resource = @import("ahem_resource.zig");

pub const MotionPreference = viewport_media.MotionPreference;
pub const ColorPreference = viewport_media.ColorPreference;
pub const ScrollBehaviorAdmission = enum {
    reject,
    /// Caller has disabled navigation, fragments, scrolling APIs and restoration.
    /// The input scroll offset is a fixed compositor coordinate, never a destination.
    static_fixed_offset,
};
pub const BodyGeometryProfile = enum { legacy, standards_block_fixture };
pub const FaceMetrics = layout.FaceMetrics;
pub const OutlineRunInk = layout.OutlineRunInk;
pub const UnicodeGlyph = layout.UnicodeGlyph;
pub const FontRequest = struct {
    family: ?cascade.FontFamily.Computed,
    font_px: f64,
    weight: f64 = 400,
    /// Borrowed normalized label for a single style run. Unicode remains
    /// opt-in at the caller; the provider must attest the whole run.
    text: []const u8,
    allow_latin: bool = false,
    letter_spacing_px: f64 = 0,
    punctuation: ?*const fn (u21) bool = null,
    allow_punctuation_fallback: bool = false,
    allow_ahem: bool = false,
    ligatures: cascade.FontLigatures = .normal,
    features: cascade.FontFeatures = .{},
    measure_clip_ink: bool = false,
    measure_outline_run_ink: bool = false,
    measure_positioned_inline_ink: bool = false,
};
pub const PositionedAsciiGlyph = struct {
    layout_advance_64: u32,
    draw_pen_65536: u32,
    substitute_glyph: u16 = 0,
};
pub const TextMetricsProvider = struct {
    ctx: *const anyopaque,
    resolve: *const fn (*const anyopaque, FontRequest) ?FaceMetrics,
    font_zero_advance_64: ?*const fn (*const anyopaque, ?cascade.FontFamily.Computed, f64, f64) ?u32 = null,
    position_ascii: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// Explicit pinned local English/ASCII consumer only; must establish
    /// one complete run with default shaping features and no wrap or fallback.
    position_local_ascii: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    position_table_ascii: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// Whether sizing may separate the primary strut from a styled prefix.
    punctuation_fallback: bool = false,
};
// Re-shape each actual line rather than assuming that isolated words retain
// their glyphs and pens after wrap. The admitted model does not support
// substitution, soft hyphen, bidi, multiple collapsed bytes, or justification.
fn proveCapturedAsciiWrap(provider: TextMetricsProvider, request: FontRequest, original: []const PositionedAsciiGlyph, lines: []const layout.Line, expected_face: u32) !void {
    if (request.text.len < 3 or request.text.len > 128 or request.text.len != original.len or
        request.letter_spacing_px != 0 or request.ligatures != .normal or !request.features.isNormal() or
        request.measure_clip_ink or request.measure_positioned_inline_ink or lines.len < 2 or lines.len > 8)
        return error.UnsupportedCapturedAsciiWrapping;
    for (request.text, 0..) |byte, index| {
        if (byte == ' ') {
            if (index == 0 or index + 1 == request.text.len or request.text[index - 1] == ' ')
                return error.UnsupportedCapturedAsciiWrapping;
        } else if (!std.ascii.isAlphanumeric(byte)) return error.UnsupportedCapturedAsciiWrapping;
        if (original[index].substitute_glyph != 0) return error.UnsupportedCapturedAsciiWrapping;
    }
    const position = provider.position_ascii orelse return error.UnsupportedCapturedAsciiWrapping;
    var at: usize = 0;
    var separate: [128]PositionedAsciiGlyph = undefined;
    for (lines, 0..) |line, i| {
        const end = line.byte_end;
        const f = line.font orelse return error.UnsupportedCapturedAsciiWrapping;
        if (line.byte_start != at or at >= end or end > request.text.len or f.face_id != expected_face or
            f.font_px != request.font_px or f.justification_slots != 0 or
            (i + 1 < lines.len and (end == request.text.len or request.text[end] != ' ')))
            return error.UnsupportedCapturedAsciiWrapping;
        var piece = request;
        piece.text = request.text[at..end];
        const local = separate[0..piece.text.len];
        const face = position(provider.ctx, piece, local) orelse return error.UnsupportedCapturedAsciiWrapping;
        if (face.face_id != expected_face) return error.UnsupportedCapturedAsciiWrapping;
        var width: u32 = 0;
        const origin = original[at].draw_pen_65536;
        for (original[at..end], local) |full, token| {
            if (full.draw_pen_65536 < origin or token.draw_pen_65536 != full.draw_pen_65536 - origin or
                token.substitute_glyph != 0 or token.layout_advance_64 != full.layout_advance_64 or
                token.draw_pen_65536 / 1024 != width) return error.UnsupportedCapturedAsciiWrapping;
            width = std.math.add(u32, width, token.layout_advance_64) catch return error.UnsupportedCapturedAsciiWrapping;
        }
        if (f.advance_64 != width) return error.UnsupportedCapturedAsciiWrapping;
        at = if (i + 1 == lines.len) end else end + 1;
    }
    if (at != request.text.len) return error.UnsupportedCapturedAsciiWrapping;
}

pub const CaptureFaceSink = viewport_media.CaptureFaceSink;
pub const CharacterReference = struct { consumed: usize, utf8_len: u4 };
pub const CharacterReferenceResolver = *const fn ([]const u8, bool, *[8]u8) ?CharacterReference;
pub const OfflineImageCapture = @import("offline_image_capture.zig");
const programmatic_document = @import("programmatic_document_proof.zig");
pub const ProgrammaticDocumentProof = programmatic_document.Proof;
pub const Preferences = struct {
    motion: MotionPreference = .no_preference,
    color: ColorPreference = .light,
    scroll_behavior: ScrollBehaviorAdmission = .reject,
    /// User wheel is proved only for this non-interactive root-flow subset.
    plain_root_wheel: bool = false,
    /// Reuses only the simple, non-interactive geometry restrictions.
    /// This never attaches first-frame pointer/focus CSS projections.
    plain_root_programmatic: bool = false,
    /// Typed one-shot state from an immutable source that is rechecked at intake.
    programmatic_document: ?ProgrammaticDocumentProof = null,

    /// One stateless certified initial frame only. The host guarantees no
    /// initial pointer target and never reuses this for pointer updates.
    initial_pointer_outside: bool = false,
    /// Fresh top-level frame with scripting disabled, no restored history,
    /// fragment navigation, active UI, input, or externally focused target.
    /// The document must separately prove no possible autofocus candidate.
    initial_focus: enum { unproved, fresh_scripts_off } = .unproved,
    /// Separate opt-in from focus. The caller has a fresh, fragmentless
    /// document and attests no response-level Refresh header.
    fragmentless_initial_snapshot: bool = false,
    body_geometry: BodyGeometryProfile = .legacy,
    text_metrics: ?TextMetricsProvider = null,
    capture_faces: ?CaptureFaceSink = null,
    offline_images: ?*OfflineImageCapture.Capture = null,
    /// Expose authored same-origin path candidates for the certified static
    /// journey host. No network operation is authorized by this field.
    navigation_links: bool = false,
    recovered_static_html: bool = false,
    recovered_static_xhtml: bool = false,
    pinned_ahem: ?*const AhemRegistration = null,
    /// Certified replay host has separately allowlisted the capture paths.
    /// Only the linked-sheet count changes; byte and cascade bounds do not.
    capture_sheet_budget: bool = false,
    reference_runtime: viewport_media.ReferenceRuntime = .unspecified,
    expanded_capture_css_budget: bool = false,
    // Only the bounded HTTP document-byte profile supplies this proof. A
    // legacy document can set a non-UTF-8 fallback for external stylesheets.
    linked_css_byte_input: enum { legacy, utf8_document, other_document_encoding } = .legacy,
    /// In the strict HTTP document-byte profile, share the WHATWG character
    /// reference tokenizer with the full tree builder. Predecoded staging
    /// must leave this null: a second pass would change text meaning.
    html_character_reference: ?CharacterReferenceResolver = null,
    archive_class_reference: ?CharacterReferenceResolver = null,
    /// Opt-in authored one-sheet first frame, revision-bound end to end.
    authored_container_generation: ?u32 = null,
    fn allowsProgrammaticCss(self: Preferences, use: programmatic_document.CssUse) bool {
        return if (self.programmatic_document) |proof| proof.permits(use) else false;
    }

    fn noCursorPaint(self: Preferences) bool {
        return self.initial_pointer_outside or self.allowsProgrammaticCss(.cursor_paint);
    }
};

pub const max_input = dom.document_byte_limit;
// Snapshot admission, staged tree and rendered runs are separate contracts.
pub const max_snapshot_nodes: u16 = 4096;
const max_staged_nodes = 1024;
const max_text_color_runs = 1024;
pub const max_inline = 1024;
pub const max_lines = 4096;
const max_navigation_href_bytes = 16 * 1024;
const link_target = @import("link_target.zig");
/// The non-certified path cannot reduce raw source through a certificate.
pub const stylesheet_byte_limit = cascade.max_linked_source;
/// Raw and normalization scratch for an opt-in linked-document certificate.
/// This is per document, not per response. The projection's rule and compiled
/// cascade budgets are independent and intentionally not raised.
pub const certified_stylesheet_byte_limit = 1024 * 1024;
// Explicit static replay only. Individual responses keep the existing cap.
pub const expanded_capture_css_byte_limit = 1280 * 1024;
pub const max_linked_stylesheets = 4;
pub const max_captured_linked_stylesheets = 8;
/// Explicit wider replay still counts every active authored occurrence.
/// Keep this independent from the per-response and aggregate byte limits.
pub const max_expanded_captured_linked_stylesheets = 32;

/// An explicit host capability for linked CSS. The view is valid until the
/// next callback, and is consumed before then. Pure callers need not supply it.
pub const ImportSheet = struct { path: []const u8, body: []const u8 };
pub const StylesheetLoader = struct {
    ctx: *anyopaque,
    load: *const fn (*anyopaque, []const u8, usize) anyerror![]const u8,
    /// Optional exact-capture anonymous stylesheet authority. Must perform
    /// public response policy, MIME and body identity checks before return.
    load_anonymous_capture: ?*const fn (*anyopaque, []const u8, usize) anyerror![]const u8 = null,
    /// Same-origin authored import graph. The path must be one of the host's
    /// stable allowlist entries; response bytes may refer to reusable scratch.
    load_recovered_import: ?*const fn (*anyopaque, ?[]const u8, []const u8, usize) anyerror!ImportSheet = null,
};
const max_attributes = 2048;
const max_fixed_capture_attributes = 4096;

pub const BorderEdge = struct { width: u32 = 0, color: ?cascade.Color = null, style: cascade.BorderStyle = .solid, current_color: bool = false };

pub const BorderEdges = struct {
    top: BorderEdge = .{},
    right: BorderEdge = .{},
    bottom: BorderEdge = .{},
    left: BorderEdge = .{},

    fn widths(self: BorderEdges) layout.Insets {
        return .{ .top = self.top.width, .right = self.right.width, .bottom = self.bottom.width, .left = self.left.width };
    }
};

pub const ColumnRule = struct { width: u32, color: cascade.Color };
pub const OutlinePaint = struct { width: u32, offset: i32, color: cascade.Color, stroke: cascade.Outline.Stroke };

const InlineSvgLine = struct {
    width: u32,
    image_width_64: ?u32 = null,

    svg_height_64: u32,
    line_height_64: u32,
    offset_y_64: u32,

    fn width64(line: InlineSvgLine) u32 {
        return line.image_width_64 orelse line.width * layout.subpixels_per_px;
    }
};

pub const OrthogonalOverlay = struct {
    clip: cascade.OrthogonalClip.Geometry,
    rect: cascade.OrthogonalClip.Box64,
    color: cascade.Color,
};
const OrthogonalOverlayPlan = struct {
    shape: cascade.OrthogonalClip.Shape,
    color: cascade.Color,
    top: i32,
    height: u32,
};

pub const BorderImagePaint = struct {
    edges: [2]cascade.BorderImageBands.Rect,
    color: cascade.Color,
};

pub const InlineUnderline = struct {
    start: usize,
    end: usize,
    color: cascade.Color,
    offset: cascade.UnderlineLength,
    thickness: cascade.UnderlineLength,
};

pub const StyledBox = struct {
    /// Proved viewport containing block of the bounded linked host lane.
    /// This geometry paints but is excluded from its root scroll extent.
    programmatic_viewport_fixed: bool = false,
    inline_underline: ?InlineUnderline = null,
    border_image: ?BorderImagePaint = null,
    inline_bands: ?cascade.StaticBackground.HorizontalBands.PaintList = null,
    orthogonal_overlay: ?OrthogonalOverlay = null,
    geometry: layout.Box,
    color: ?cascade.Color,
    source_node: u32,
    control: bool,
    disabled: bool,
    background_color: ?cascade.Color = null,
    exterior_shadow: ?@FieldType(cascade.BoxShadow, "exterior") = null,
    inset_shadow: ?@FieldType(cascade.BoxShadow, "inset") = null,
    outline: ?OutlinePaint = null,
    hidden_box_paint: bool = false,
    snap_rectangular_css_paint: bool = false,
    paint_sticky_inset_band: bool = false,
    inline_svg_line: ?InlineSvgLine = null,
    border_color: ?cascade.Color = null,
    border_width: u32 = 0,
    border_edges: ?BorderEdges = null,
    radii: cascade.PaintRadius.Specified = @splat(.{}),
    background_clip: cascade.BackgroundClip = .border_box,
    used_padding: layout.Insets = .{},
    opacity: f64 = 1,
    underline: bool = false,
    underline_color: ?cascade.Color = null,
    underline_offset: cascade.UnderlineLength = .auto,
    underline_thickness: cascade.UnderlineLength = .auto,
    column_rule: ?ColumnRule = null,
    paint_order: i64 = 0,
    cursor: ?cascade.CursorKeyword = null,
    intrinsic_overlay: bool = false,
    control_group: ?u32 = null,
    control_group_scroll_y: u32 = 0,
};
const GlyphFaceRun = struct { start: usize, end: usize, face_id: u32, font_px: ?f64 = null, raise_64: i32 = 0 };
const TextColorRun = struct { start: usize, end: usize, color: ?cascade.Color };
const HrefSpan = struct { start: u16, len: u16 };
const Span = struct {
    start: usize = 0,
    len: usize = 0,
    pending: bool = false,
    forced_break: bool = false,
    pending_weight: f64 = 400,
};

pub const SvgViewport = svg_shapes.Band;
pub const SvgPath = struct {
    slice: HrefSpan,
    fill: cascade.Color,
    rule: svg_shapes.Rule,
    stroke: ?svg_shapes.Stroke = null,
};
pub const SvgGraphic = struct {
    view_box: SvgViewport,
    blockified_flex: bool = false,
    exact_block_viewport: bool = false,
    cover: bool = false,
    start: u8,
    count: u8,
};

pub const SvgBackground = union(enum) {
    svg: struct { graphic: SvgGraphic, rect: layout.Rect },
    diagonal: static_svg_background.RepeatDiagonal,
    conic: ConicPaint,
};
pub const ConicPaint = struct { gradient: cascade.StaticBackground.Conic.Gradient, rect: layout.Rect, radius: u32 };
const static_svg_background = @import("static_svg_background.zig");
const html_image = @import("html_image.zig");

pub const BodyPaint = struct {
    /// Viewport-local, clipped opaque fill. No node/action identity.
    rect: layout.Rect,
    color: cascade.Color,
    precise: ?layout.VerticalGeometry = null,
};

/// Owns normalized text and geometry. No allocation or source slice survives build.
pub const Frame = struct {
    backdrop: ?struct { owner: u32, filter: cascade.BackdropFilter } = null,
    result: layout.Result = .{ .boxes_written = 0, .lines_written = 0, .document_height = 0 },
    boxes: [layout.max_blocks]StyledBox = undefined,
    lines: [max_lines]layout.Line = undefined,
    labels: [layout.max_text_bytes]u8 = undefined,
    spans: [layout.max_blocks]Span = undefined,
    used: usize = 0,
    // A clip removes ink, not an already authored accessible action name.
    clipped_action_names: [4096]u8 = undefined,
    clipped_action_name_used: usize = 0,
    clipped_action_name_spans: [layout.max_blocks]?HrefSpan = @splat(null),
    svg_bytes: [32768]u8 = undefined,
    svg_bytes_used: usize = 0,
    svg_paths: [96]SvgPath = undefined,
    svg_path_count: u8 = 0,
    svg_graphics: [layout.max_blocks]?SvgGraphic = @splat(null),
    background_svgs: [layout.max_blocks]?SvgBackground = @splat(null),
    text_color_runs: [max_text_color_runs]TextColorRun = undefined,
    text_color_run_count: usize = 0,
    certification: ?Certification = null,
    canvas_color: ?cascade.Color = null,
    fallback_text_color: ?cascade.Color = null,
    /// Standards fixture body border box in document coordinates. It is
    /// metadata, not a synthetic DOM node, action, or compositor leaf.
    body_geometry: ?layout.Rect = null,
    body_geometry_precision: ?layout.VerticalGeometry = null,
    body_paint: ?BodyPaint = null,
    glyph_origins_64: [layout.max_text_bytes]u32 = undefined,
    glyph_draw_sub64: [layout.max_text_bytes]u16 = @splat(0),
    // Sparse, byte-keyed single ASCII substitutions; Unicode spans and
    // accessible label bytes remain separate.
    substituted_ascii: [512]struct { absolute: usize, glyph: u16 } = undefined,
    substituted_ascii_count: usize = 0,
    inline_glyph_faces: [max_text_color_runs]GlyphFaceRun = undefined,
    inline_glyph_face_count: usize = 0,

    unicode_glyphs: [512]UnicodeGlyph = undefined,
    unicode_glyph_count: usize = 0,
    navigation_href_bytes: [max_navigation_href_bytes]u8 = undefined,
    navigation_href_used: usize = 0,
    navigation_href_spans: [layout.max_blocks]?HrefSpan = @splat(null),

    pub fn inlineGlyphFace(self: *const Frame, box_index: usize, byte_index: usize, default: u32) u32 {
        return if (self.inlineGlyphRun(box_index, byte_index)) |run| run.face_id else default;
    }

    pub fn inlineGlyphSize(self: *const Frame, box_index: usize, byte_index: usize, default: f64) f64 {
        return if (self.inlineGlyphRun(box_index, byte_index)) |run| run.font_px orelse default else default;
    }

    pub fn inlineGlyphRaise(self: *const Frame, box_index: usize, byte_index: usize) i32 {
        return if (self.inlineGlyphRun(box_index, byte_index)) |run| run.raise_64 else 0;
    }

    fn inlineGlyphRun(self: *const Frame, box_index: usize, byte_index: usize) ?GlyphFaceRun {
        const index = self.spans[box_index].start + byte_index;
        var low: usize = 0;
        var high = self.inline_glyph_face_count;
        while (low < high) {
            const mid = low + (high - low) / 2;
            const run = self.inline_glyph_faces[mid];
            if (index < run.start) high = mid else if (index >= run.end) low = mid + 1 else return run;
        }
        return null;
    }

    fn appendInlineGlyphFace(self: *Frame, start: usize, end: usize, face_id: u32, font_px: ?f64) !void {
        if (self.inline_glyph_face_count == self.inline_glyph_faces.len) return error.InputLimit;
        self.inline_glyph_faces[self.inline_glyph_face_count] = .{ .start = start, .end = end, .face_id = face_id, .font_px = font_px };
        self.inline_glyph_face_count += 1;
    }

    /// The authored path candidate, not an origin or permission to fetch.
    /// This storage belongs to the frame and outlives the source document.
    pub fn navigationHref(self: *const Frame, box_index: usize) ?[]const u8 {
        if (box_index >= self.result.boxes_written) return null;
        const span = self.navigation_href_spans[box_index] orelse return null;
        return self.navigation_href_bytes[span.start..][0..span.len];
    }

    fn appendNavigationHref(self: *Frame, box_index: usize, href: []const u8) !void {
        if (href.len > self.navigation_href_bytes.len - self.navigation_href_used) return error.NavigationHrefLimit;
        self.navigation_href_spans[box_index] = .{ .start = @intCast(self.navigation_href_used), .len = @intCast(href.len) };
        @memcpy(self.navigation_href_bytes[self.navigation_href_used..][0..href.len], href);
        self.navigation_href_used += href.len;
    }

    fn appendClippedActionName(self: *Frame, box_index: usize, label_text: []const u8) !void {
        var span: Span = .{ .start = self.clipped_action_name_used };
        try normalize(self.clipped_action_names[self.clipped_action_name_used..], &span, label_text, .normal, true, null);
        if (span.len == 0) return error.UnsupportedClippedActionLabel;
        self.clipped_action_name_spans[box_index] = .{ .start = @intCast(span.start), .len = @intCast(span.len) };
        self.clipped_action_name_used += span.len;
    }

    pub fn actionName(self: *const Frame, box_index: usize, fallback: []const u8) []const u8 {
        const span = self.clipped_action_name_spans[box_index] orelse return fallback;
        return self.clipped_action_names[span.start..][0..span.len];
    }

    fn appendSvg(self: *Frame, box_index: usize, picture: *const svg_shapes.Picture, blockified_flex: bool) !void {
        var graphic = try self.internSvg(picture);
        graphic.blockified_flex = blockified_flex;
        self.svg_graphics[box_index] = graphic;
    }

    fn internSvg(self: *Frame, svg: *const svg_shapes.Picture) !SvgGraphic {
        const begin = self.svg_path_count;
        for (svg.items()) |primitive| {
            if (primitive.data.len > self.svg_bytes.len - self.svg_bytes_used or self.svg_path_count == self.svg_paths.len)
                return error.SvgPathLimit;
            self.svg_paths[self.svg_path_count] = .{
                .slice = .{ .start = @intCast(self.svg_bytes_used), .len = @intCast(primitive.data.len) },
                .fill = primitive.paint,
                .stroke = primitive.stroke,
                .rule = primitive.rule,
            };
            @memcpy(self.svg_bytes[self.svg_bytes_used..][0..primitive.data.len], primitive.data);
            self.svg_bytes_used += primitive.data.len;
            self.svg_path_count += 1;
        }
        return .{ .view_box = svg.view_box, .start = begin, .count = self.svg_path_count - begin };
    }

    pub fn svgPathData(self: *const Frame, path: SvgPath) []const u8 {
        return self.svg_bytes[path.slice.start..][0..path.slice.len];
    }

    /// Inline color overlays refer to normalized label byte offsets, not source
    /// pointers. Geometry, block-level paint and accessible labels are unchanged.
    pub fn textColorAt(self: *const Frame, box_index: usize, byte_index: usize) ?cascade.Color {
        const index = self.spans[box_index].start + byte_index;
        var low: usize = 0;
        var high = self.text_color_run_count;
        while (low < high) {
            const mid = low + (high - low) / 2;
            const run = self.text_color_runs[mid];
            if (index < run.start) high = mid else if (index >= run.end) low = mid + 1 else return run.color;
        }
        return self.boxes[box_index].color;
    }

    fn appendTextColor(self: *Frame, start: usize, end: usize, color: ?cascade.Color) !void {
        if (start == end) return;
        if (self.text_color_run_count > 0) {
            const prior = &self.text_color_runs[self.text_color_run_count - 1];
            if (prior.end == start and std.meta.eql(prior.color, color)) {
                prior.end = end;
                return;
            }
        }
        if (self.text_color_run_count == self.text_color_runs.len) return error.InputLimit;
        self.text_color_runs[self.text_color_run_count] = .{ .start = start, .end = end, .color = color };
        self.text_color_run_count += 1;
    }

    /// Absolute document x in 1/64px units. Only call for bytes in a
    /// published Line with non-null font; skipped wrapping spaces have no glyph.
    /// Byte offsets are relative to the normalized label. Only admitted
    /// explicit direct glyph starts have stored glyph IDs; never return a byte fallback.
    pub fn unicodeGlyphAt(self: *const Frame, box_index: usize, byte_index: usize) ?UnicodeGlyph {
        if (box_index >= self.result.boxes_written or byte_index >= self.spans[box_index].len) return null;
        const start = self.spans[box_index].start + byte_index;
        var lo: usize = 0;
        var hi = self.unicode_glyph_count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            var glyph = self.unicode_glyphs[mid];
            if (start < glyph.byte_start) hi = mid else if (start > glyph.byte_start) lo = mid + 1 else {
                glyph.byte_start = byte_index;
                return glyph;
            }
        }
        return null;
    }

    /// Every byte of a painted direct glyph maps to its full original,
    /// label-relative UTF-8 span, not to its glyph-lookup scalar.
    pub fn unicodeSelectionSpan(self: *const Frame, box_index: usize, byte_index: usize) ?struct { start: usize, end: usize } {
        if (box_index >= self.result.boxes_written or byte_index >= self.spans[box_index].len) return null;
        const span = self.spans[box_index];
        const index = span.start + byte_index;
        var lo: usize = 0;
        var hi = self.unicode_glyph_count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const glyph = self.unicode_glyphs[mid];
            if (index < glyph.byte_start) hi = mid else if (index >= glyph.byte_start + glyph.byte_len) lo = mid + 1 else {
                if (glyph.byte_start < span.start or glyph.byte_start + glyph.byte_len > span.start + span.len) return null;
                return .{ .start = glyph.byte_start - span.start, .end = glyph.byte_start - span.start + glyph.byte_len };
            }
        }
        return null;
    }

    pub fn asciiGlyphSubstitute(self: *const Frame, box_index: usize, byte_index: usize) ?u16 {
        const key = self.spans[box_index].start + byte_index;
        const rows = self.substituted_ascii[0..self.substituted_ascii_count];
        var lo: usize = 0;
        var hi: usize = rows.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (key < rows[mid].absolute) hi = mid else if (key > rows[mid].absolute) lo = mid + 1 else return rows[mid].glyph;
        }
        return null;
    }

    fn appendAsciiSubstitution(self: *Frame, absolute: usize, glyph: u16) !void {
        if (glyph == 0 or absolute >= self.used or self.substituted_ascii_count == self.substituted_ascii.len or
            (self.substituted_ascii_count != 0 and self.substituted_ascii[self.substituted_ascii_count - 1].absolute >= absolute))
            return error.UnsupportedFontFeatureScope;
        self.substituted_ascii[self.substituted_ascii_count] = .{ .absolute = absolute, .glyph = glyph };
        self.substituted_ascii_count += 1;
    }

    pub fn glyphDrawSub64(self: *const Frame, box_index: usize, byte_index: usize) u16 {
        return self.glyph_draw_sub64[self.spans[box_index].start + byte_index];
    }

    pub fn glyphX64(self: *const Frame, box_index: usize, byte_index: usize) u32 {
        return self.glyph_origins_64[self.spans[box_index].start + byte_index];
    }

    /// IDs are local to this frame; they are not revision-stamped action tokens.
    pub fn label(self: *const Frame, id: u32) ?[]const u8 {
        for (self.boxes[0..self.result.boxes_written], self.spans[0..self.result.boxes_written]) |box, span| {
            if (box.geometry.id == id) return self.labels[span.start..][0..span.len];
        }
        return null;
    }

    /// Hit testing operates only on published boxes and viewport coordinates.
    pub fn hit(self: *const Frame, x: u32, y: u32) ?u32 {
        const boxes = self.boxes[0..self.result.boxes_written];
        for (boxes, 0..) |box, i| {
            if (!box.geometry.actionable or !box.geometry.containsVisible(x, y)) continue;
            const group = box.control_group orelse return box.geometry.id;
            if (!groupedControlHit(box, x, y)) continue;
            var chosen = box.geometry.id;
            for (boxes[i + 1 ..]) |other| {
                if (other.control_group != group) break;
                if (other.geometry.actionable and other.geometry.containsVisible(x, y) and groupedControlHit(other, x, y)) chosen = other.geometry.id;
            }
            return chosen;
        }
        return null;
    }
};

const Attrs = struct {
    id: ?[]const u8 = null,
    classes: ?[]const u8 = null,
    style: ?[]const u8 = null,
    media: ?[]const u8 = null,
    kind: ?[]const u8 = null,
    rel: ?[]const u8 = null,
    href: ?[]const u8 = null,
    duplicate_href: bool = false,
    title: ?[]const u8 = null,
    integrity: ?[]const u8 = null,
    crossorigin: ?[]const u8 = null,
    referrerpolicy: ?[]const u8 = null,
    hidden: bool = false,
    disabled: bool = false,
};
const Opening = struct { attrs: Attrs, after: usize };

fn whitespace(c: u8) bool {
    return switch (c) {
        ' ', '\n', '\r', '\x0c', '\t' => true,
        else => false,
    };
}

fn isAny(name: []const u8, candidates: []const []const u8) bool {
    for (candidates) |candidate| if (dom.eq(name, candidate)) return true;
    return false;
}

const AttributeBuffer = struct {
    storage: []cascade.Attribute,
    used: usize = 0,
    decoded: []u8,
    decoded_used: usize = 0,
    html_character_reference: ?CharacterReferenceResolver = null,
    authenticated_class_reference: ?CharacterReferenceResolver = null,
    stock_unquoted_anchor_href: bool = false,

    fn append(self: *AttributeBuffer, start: usize, key: []const u8, value: []const u8) !void {
        for (self.storage[start..self.used]) |attribute| {
            if (dom.eq(attribute.name, key)) return;
        }
        if (self.used == self.storage.len) return error.AttributeLimit;
        self.storage[self.used] = .{ .name = key, .value = value };
        self.used += 1;
    }

    fn decode(self: *AttributeBuffer, raw: []const u8, class_value: bool) ![]const u8 {
        if (self.html_character_reference orelse (if (class_value) self.authenticated_class_reference else null)) |resolve| {
            if (std.mem.indexOfAny(u8, raw, "&\r") == null) return raw;
            const start = self.decoded_used;
            var i: usize = 0;
            while (i < raw.len) {
                if (raw[i] == '&') {
                    var utf8: [8]u8 = undefined;
                    if (resolve(raw[i..], true, &utf8)) |ref| {
                        try self.appendDecoded(utf8[0..ref.utf8_len]);
                        i += ref.consumed;
                        continue;
                    }
                }
                if (raw[i] == '\r') {
                    if (i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
                    try self.appendDecoded("\n");
                } else try self.appendDecoded(raw[i..][0..1]);
                i += 1;
            }
            return self.decoded[start..self.decoded_used];
        }
        if (std.mem.indexOfScalar(u8, raw, '&') == null) return raw;
        const start = self.decoded_used;
        var i: usize = 0;
        while (i < raw.len) {
            if (self.decoded_used == self.decoded.len) return error.AttributeLimit;
            if (raw[i] == '&') {
                if (asciiEntity(raw[i..]) catch null) |entity| {
                    self.decoded[self.decoded_used] = entity.byte;
                    self.decoded_used += 1;
                    i += entity.consumed;
                    continue;
                }
            }
            self.decoded[self.decoded_used] = raw[i];
            self.decoded_used += 1;
            i += 1;
        }
        return self.decoded[start..self.decoded_used];
    }

    fn appendDecoded(self: *AttributeBuffer, bytes: []const u8) !void {
        if (bytes.len > self.decoded.len - self.decoded_used) return error.AttributeLimit;
        @memcpy(self.decoded[self.decoded_used..][0..bytes.len], bytes);
        self.decoded_used += bytes.len;
    }
};

fn opening(source: []const u8, name: []const u8, sink: ?*AttributeBuffer) !Opening {
    // DOM element name slices borrow directly from the original document.
    var i = @intFromPtr(name.ptr) - @intFromPtr(source.ptr) + name.len;
    var attrs: Attrs = .{};
    const attr_start = if (sink) |buffer| buffer.used else 0;
    while (i < source.len) {
        if (whitespace(source[i]) or (source[i] == '/' and i + 1 < source.len and source[i + 1] == '>')) {
            i += 1;
            continue;
        }
        if (source[i] == '>') return .{ .attrs = attrs, .after = i + 1 };
        const start = i;
        while (i < source.len and !whitespace(source[i]) and std.mem.indexOfScalar(u8, "='\"<>/", source[i]) == null) : (i += 1) {}
        if (i == start) return error.UnsupportedAttributeSyntax;
        const key = source[start..i];
        while (i < source.len and whitespace(source[i])) : (i += 1) {}
        var value: []const u8 = "";
        if (i < source.len and source[i] == '=') {
            i += 1;
            while (i < source.len and whitespace(source[i])) : (i += 1) {}
            if (i == source.len or source[i] == '>') return error.UnsupportedAttributeSyntax;
            const quote = source[i];
            if (quote == '"' or quote == '\'') {
                i += 1;
                const end = std.mem.indexOfScalarPos(u8, source, i, quote) orelse return error.UnsupportedAttributeSyntax;
                value = source[i..end];
                i = end + 1;
                if (i < source.len and !whitespace(source[i]) and source[i] != '>' and source[i] != '/') return error.UnsupportedAttributeSyntax;
            } else {
                const begin = i;
                const allow_url_equals = if (sink) |buffer| buffer.stock_unquoted_anchor_href and dom.eq(name, "a") and dom.eq(key, "href") else false;
                while (i < source.len and !whitespace(source[i]) and source[i] != '>') : (i += 1) {
                    // HTML records a parse error for '=' here but keeps it
                    // as part of the unquoted attribute value. Preserve it
                    // only for passive anchor URLs in the bounded capture.
                    if (source[i] == '=' and allow_url_equals) continue;
                    if (std.mem.indexOfScalar(u8, "='\"`<", source[i]) != null) return error.UnsupportedAttributeSyntax;
                }
                value = source[begin..i];
            }
        }
        if (sink) |buffer| {
            value = try buffer.decode(value, dom.eq(key, "class"));
            try buffer.append(attr_start, key, value);
        }
        if (dom.eq(key, "hidden")) attrs.hidden = true;
        if (dom.eq(key, "disabled")) attrs.disabled = true;
        if (dom.eq(key, "href") and attrs.href != null) attrs.duplicate_href = true;
        const slots = .{
            .{ "id", &attrs.id },                   .{ "class", &attrs.classes },                 .{ "style", &attrs.style },
            .{ "media", &attrs.media },             .{ "type", &attrs.kind },                     .{ "rel", &attrs.rel },
            .{ "href", &attrs.href },               .{ "title", &attrs.title },                   .{ "integrity", &attrs.integrity },
            .{ "crossorigin", &attrs.crossorigin }, .{ "referrerpolicy", &attrs.referrerpolicy },
        };
        inline for (slots) |slot| {
            if (dom.eq(key, slot[0]) and slot[1].* == null) slot[1].* = value;
        }
    }
    return error.UnsupportedAttributeSyntax;
}

fn historyFreeHref(href: ?[]const u8) bool {
    const raw = href orelse return true;
    const value = std.mem.trim(u8, raw, " \t\r\n\x0c");
    // Empty href can already paint as visited in a fresh stock Chromium
    // shell even while CSSOM masks the state. Exclude it and ambiguous
    // same-document/escape prefixes from the reference-equivalent profile.
    if (value.len == 0 or std.mem.indexOfAny(u8, value, "\x00\t\r\n\x0c\\") != null) return false;
    if (value[0] == '#' or value[0] == '?' or value[0] == '&') return false;
    return true;
}

fn rawStyle(source: []const u8, begin: usize) ![]const u8 {
    var i = begin;
    while (i + 7 <= source.len) : (i += 1) {
        if (!dom.eq(source[i..][0..7], "</style")) continue;
        var end = i + 7;
        while (end < source.len and std.ascii.isWhitespace(source[end])) : (end += 1) {}
        if (end < source.len and source[end] == '>') return source[begin..i];
    }
    return error.UnclosedElement;
}

/// A scripts-off canvas displays its fallback children, rather than a
/// replaced bitmap. An unpainted ordinary empty inline contributes no
/// active line; its width/height and vertical margins are inapplicable.
fn emptyCanvasFallback(doc: dom.Document, source: usize, style: cascade.Style, generated: GeneratedBoxes) bool {
    if (generated.active() or generated.first_letter != null) return false;
    if (style.display == .none) return true;
    if ((style.display orelse .inline_box) != .inline_box or !rowStyleBase(style) or
        (style.position orelse .static) != .static or style.clip != null or hasPhysicalBorder(style) or style.hasCornerPaint() or
        hasBackgroundImage(style) or (style.background_color != null and style.background_color.?.a != 0) or
        !cascade.MarginLength.isZero(style.margin_left) or !cascade.MarginLength.isZero(style.margin_right) or
        !std.meta.eql(rowPadding(style) catch return false, layout.Insets{}) or
        (style.outline_style orelse .none) != .none or (style.vertical_align orelse .baseline) != .baseline or
        (style.white_space orelse .normal) != .normal or (style.text_decoration_line orelse .none) != .none)
        return false;
    for (doc.nodes[source + 1 ..], source + 1..) |node, i| {
        if (!isDescendant(doc, i, source)) break;
        if (node.kind != .text or dom.trim(node.value).len != 0) return false;
    }
    return true;
}

fn inert(tag: []const u8) bool {
    return isAny(tag, &.{ "template", "iframe", "object", "svg", "math", "noscript", "canvas", "script", "textarea", "title" });
}

const NodeInfo = struct {
    attrs: Attrs = .{},
    classes: [cascade.max_element_classes][]const u8 = undefined,
    element: ?cascade.Element = null,
    first_legend: ?usize = null,
};

/// Read-only attributes from the same tree revision as the nodes. These are
/// already decoded by HTML parsing and must not be interpreted as source.
pub const TreeAttrs = struct {
    attributes: []const cascade.Attribute = &.{},
    hidden_override: ?bool = null,
};

fn parsedAttrs(item: TreeAttrs, buffer: *AttributeBuffer) !Attrs {
    const start = buffer.used;
    var out: Attrs = .{};
    for (item.attributes) |attr| {
        if (item.hidden_override == false and dom.eq(attr.name, "hidden")) continue;
        try buffer.append(start, attr.name, attr.value);
        if (dom.eq(attr.name, "hidden")) out.hidden = true;
        if (dom.eq(attr.name, "disabled")) out.disabled = true;
        if (dom.eq(attr.name, "href") and out.href != null) out.duplicate_href = true;
        const fields = .{
            .{ "id", &out.id },                   .{ "class", &out.classes },                 .{ "style", &out.style },
            .{ "media", &out.media },             .{ "type", &out.kind },                     .{ "rel", &out.rel },
            .{ "href", &out.href },               .{ "title", &out.title },                   .{ "integrity", &out.integrity },
            .{ "crossorigin", &out.crossorigin }, .{ "referrerpolicy", &out.referrerpolicy },
        };
        inline for (fields) |slot| if (dom.eq(attr.name, slot[0]) and slot[1].* == null) {
            slot[1].* = attr.value;
        };
    }
    if (item.hidden_override == true) {
        out.hidden = true;
        try buffer.append(start, "hidden", "");
    }
    return out;
}

// Walk only the already-built immutable HTML tree; a foreignObject
// boundary exits the SVG namespace and must not receive the path exception.
fn reactMetadataIdentity(source: []const u8) bool {
    if (source.len != 252513) return false;
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &hash, .{});
    const digest = std.fmt.bytesToHex(hash, .lower);
    return std.mem.eql(u8, &digest, "8c7b2b5af57ffa1a660a40b44e04fca442818526017c85353ff3be82f7c0287e");
}

fn archivedSvgPath(doc: dom.Document, index: usize) bool {
    if (!std.mem.eql(u8, doc.nodes[index].value, "path")) return false;
    var p = doc.nodes[index].parent;
    while (p) |parent| : (p = doc.nodes[parent].parent) {
        const node = doc.nodes[parent];
        if (node.kind != .element) continue;
        if (dom.eq(node.value, "foreignObject") or dom.eq(node.value, "math")) return false;
        if (dom.eq(node.value, "svg")) return true;
    }
    return false;
}

fn indexElements(
    source: []const u8,
    tree_attrs: ?[]const TreeAttrs,
    doc: dom.Document,
    indexes: []NodeInfo,
    attributes: *AttributeBuffer,
    previous_element: []?usize,
    implied_shell: ImpliedShell,
    xml_names: bool,
    archive_allocator: ?std.mem.Allocator,
    react_metadata: bool,
) !void {
    @memset(indexes, .{});
    @memset(previous_element, null);
    for (doc.nodes, 0..) |node, i| {
        if (node.kind == .text and node.value.len != 0) {
            if (node.parent) |parent| {
                if (indexes[parent].element) |*parent_element| {
                    if (!dom.eq(parent_element.tag, "template")) parent_element.has_text_child = true;
                }
            }
        }
        if (node.kind != .element) continue;
        const info = &indexes[i];
        const start = attributes.used;
        info.attrs = if (tree_attrs) |rows| try parsedAttrs(rows[i], attributes) else (try opening(source, node.value, attributes)).attrs;
        var n: usize = 0;
        var class_slots: [][]const u8 = &info.classes;
        var tokens = std.mem.tokenizeAny(u8, info.attrs.classes orelse "", " \t\r\n\x0c");
        while (tokens.next()) |token| {
            if (n == class_slots.len) {
                const archive = archive_allocator orelse return error.ElementLimit;
                const max_classes: usize = if (react_metadata) cascade.max_react_archive_classes else cascade.max_archive_classes;
                if (n == max_classes) return error.ElementLimit;
                const overflow = try archive.alloc([]const u8, max_classes);
                @memcpy(overflow[0..n], class_slots);
                class_slots = overflow;
            }
            class_slots[n] = token;
            n += 1;
        }
        var first_child = true;
        var preceding: ?usize = null;
        if (node.parent) |parent| {
            if (previous_element[parent]) |previous| {
                indexes[previous].element.?.last_child = false;
                first_child = false;
                preceding = previous;
            }
            previous_element[parent] = i;
            if (dom.eq(node.value, "legend") and indexes[parent].first_legend == null)
                indexes[parent].first_legend = i;
        }
        // Text/element nesting alone is not a complete foreign-content
        // namespace oracle (e.g. HTML at SVG integration points). Keep that
        // subtree unknown for case-only outcomes; ordinary HTML is proven.
        const dir_values = if (xml_names) .exact else if (dom.eq(node.value, "svg") or dom.eq(node.value, "math"))
            .unknown
        else if (node.parent) |up|
            if (indexes[up].element) |parent_info| parent_info.html_dir_values else .unknown
        else
            .folded;
        info.element = .{
            .tag = node.value,
            .xml_names = xml_names,
            .html_dir_values = dir_values,
            .relational_tree_complete = implied_shell == .none,
            .id = info.attrs.id,
            .classes = class_slots[0..n],
            .archive_attribute_budget = archive_allocator != null,
            .react_archive_metadata = react_metadata,
            .react_archive_svg_path = react_metadata and archivedSvgPath(doc, i),
            .attributes = attributes.storage[start..attributes.used],
            .root = implied_shell == .none and (if (node.parent) |p| doc.nodes[p].kind != .element and first_child else true),
            .first_child = first_child,
            .last_child = true,
        };
        const current = if (info.element) |*e| e else unreachable;
        if (preceding) |previous| {
            const older = if (indexes[previous].element) |*e| e else unreachable;
            older.next_element = current;
            current.previous_element = older;
        } else if (node.parent) |parent| {
            if (indexes[parent].element) |*parent_element| {
                // Inert template content is not in the template element's
                // selector tree, even if a legacy parser puts it below it.
                if (!dom.eq(parent_element.tag, "template")) parent_element.first_element_child = current;
            }
        }
    }
    // Disabled fieldset inheritance is DOM state, not inherited CSS.
    for (doc.nodes, 0..) |node, i| {
        const item = if (indexes[i].element) |*e| e else continue;
        const button = dom.eq(node.value, "button");
        const fieldset = dom.eq(node.value, "fieldset");
        const select = dom.eq(node.value, "select");
        if (!button and !fieldset and !select) continue;
        item.disabled = indexes[i].attrs.disabled;
        var child = i;
        var parent = node.parent;
        while (parent) |p| : (parent = doc.nodes[p].parent) {
            if (indexes[p].attrs.disabled and dom.eq(doc.nodes[p].value, "fieldset") and
                (indexes[p].first_legend == null or indexes[p].first_legend.? != child))
            {
                item.disabled = true;
                break;
            }
            child = p;
        }
        item.enabled = !item.disabled;
    }
}

fn clippedContainedRect(raw: ?layout.Rect, scope: ?layout.Rect) ?layout.Rect {
    const child = raw orelse return null;
    const b = scope orelse return null;
    const x = @max(child.x, b.x);
    const y = @max(child.y, b.y);
    const right = @min(child.x + child.width, b.x + b.width);
    const bottom = @min(child.y + child.height, b.y + b.height);
    if (right <= x or bottom <= y) return null;
    return .{ .x = x, .y = y, .width = right - x, .height = bottom - y };
}

fn compute(program: *const cascade.Program, doc: dom.Document, indexes: []const NodeInfo, index: usize, inherited: cascade.Computed, allocator: std.mem.Allocator, scratch_allocator: std.mem.Allocator, implied_shell: ImpliedShell, boxes: *GeneratedBoxes, stage: ?*stages.Stage) !cascade.Computed {
    const inline_source = indexes[index].attrs.style;
    if (inline_source) |source| {
        if (source.len > max_inline) return error.InlineStyleLimit;
        if (std.mem.indexOfAny(u8, source, "{}&") != null) return error.UnsupportedInlineSyntax;
    }
    var ancestors: [64]cascade.Element = undefined;
    var count: usize = 0;
    var parent = doc.nodes[index].parent;
    while (parent) |p| : (parent = doc.nodes[p].parent) {
        if (indexes[p].element) |value| {
            if (count == ancestors.len) return error.ElementLimit;
            ancestors[count] = value;
            count += 1;
        }
    }
    if (implied_shell == .html_and_body) {
        if (count == ancestors.len) return error.ElementLimit;
        ancestors[count] = fragment_body;
        count += 1;
    }
    if (implied_shell != .none) {
        if (count == ancestors.len) return error.ElementLimit;
        ancestors[count] = fragment_html;
        count += 1;
    }
    const element = indexes[index].element.?;
    const parents = ancestors[0..count];
    const resolved = if (stage) |current| computed: {
        // Walk real DOM parents, not a paint parent or the most recently
        // measured host. The subject itself is never its own candidate.
        var nearest: ?stages.Host = null;
        var block: ?stages.Host = null;
        var ancestor = doc.nodes[index].parent;
        while (ancestor) |p| : (ancestor = doc.nodes[p].parent) {
            if (current.sourceHost(p)) |host| {
                if (nearest == null) nearest = host;
                if (host.block != null) {
                    block = host;
                    break;
                }
            }
        }
        var subject: stages.Subject = .{
            .stage = current,
            .eligible_host = nearest,
            .block_host = block,
            .root_font_px = inherited.root_font_px,
        };
        var computed = try program.computeAtFrontier(current.generation, subject.frontier(program), element, parents, inline_source, inherited, allocator, scratch_allocator);
        if (inline_source != null and computed.style.container_type != .size) return error.UnprovenContainerFrame;
        if (computed.style.height) |h| if (h == .container_length) {
            // Only the fixed-height ordinary block path can consume this
            // witness. It may not escape into a form, flex, or writing mode.
            if (!normalBlockTag(element.tag) or positionForHeightProjection(computed.style)) return error.UnprovenContainerFrame;
            computed.style.height = .{ .px = try subject.height(h.container_length) };
        };
        if (computed.style.margin_bottom) |margin| if (margin == .cqw) {
            if (!normalBlockTag(element.tag) or positionForHeightProjection(computed.style))
                return error.UnprovenContainerFrame;
            const small = if (program.font_viewport) |viewport|
                (if (viewport.small) |fixed| fixed.width else null)
            else
                null;
            computed.style.margin_bottom = .{ .px = try subject.marginForWidth(margin.cqw, small) };
        };
        break :computed computed;
    } else try program.computeResolvedWithScratch(element, parents, inline_source, inherited, allocator, scratch_allocator);
    if (!indexes[index].attrs.hidden and resolved.style.display != .none) {
        if (resolved.style.text_overflow == .ellipsis and !dom.eq(element.tag, "select"))
            return error.UnsupportedTextOverflowScope;
        if (clipTag(resolved.style.clip_path) == .polygon) return error.UnsupportedClipPathGeometry;
        boxes.* = try observeGenerated(program, element, parents, resolved, scratch_allocator);
    }
    return resolved;
}

const GeneratedBoxes = struct {
    before: ?cascade.Style = null,
    after: ?cascade.Style = null,
    first_letter: ?cascade.Computed = null,

    fn active(self: GeneratedBoxes) bool {
        return self.before != null or self.after != null;
    }
};

/// Generated boxes have a separate cascade target; no synthetic DOM nodes.
fn observeGenerated(program: *const cascade.Program, element: cascade.Element, ancestors: []const cascade.Element, origin: cascade.Computed, scratch_allocator: std.mem.Allocator) !GeneratedBoxes {
    if (!program.has_generated) return .{};
    // A supported selector is not a supported placeholder rasterizer.
    // This invocation is reached only for a visible origin's own cascade;
    // the tree walk already excludes a display:none/hidden ancestor.
    if (isAny(element.tag, &.{ "input", "textarea" }) and try program.matchesPlaceholder(element, ancestors))
        return error.UnsupportedVisiblePlaceholder;
    var result: GeneratedBoxes = .{};
    var storage: std.heap.ArenaAllocator = .init(scratch_allocator);
    defer storage.deinit();
    if (try program.matchesFirstLetter(element, ancestors)) {
        const first = try program.computeGeneratedWithScratch(.first_letter, element, ancestors, origin, storage.allocator(), scratch_allocator);
        var reject_unmodeled = first.style;
        if (!std.meta.eql(reject_unmodeled.font_family, origin.style.font_family) or
            reject_unmodeled.color_scheme != origin.style.color_scheme or
            reject_unmodeled.direction != origin.style.direction or
            reject_unmodeled.text_align != origin.style.text_align or
            reject_unmodeled.text_align_last != origin.style.text_align_last or
            reject_unmodeled.text_transform != origin.style.text_transform)
            return error.UnsupportedFirstLetter;
        reject_unmodeled.color = null;
        reject_unmodeled.color_scheme = null;
        reject_unmodeled.font_size = null;
        reject_unmodeled.font_weight = null;
        reject_unmodeled.font_family = null;
        reject_unmodeled.line_height = null;
        reject_unmodeled.vertical_align = null;
        reject_unmodeled.caption_side = null;
        reject_unmodeled.direction = null;
        reject_unmodeled.text_align = null;
        reject_unmodeled.text_align_last = null;
        reject_unmodeled.text_transform = null;
        if (first.style.text_wrap_mode == origin.style.text_wrap_mode) reject_unmodeled.text_wrap_mode = null;
        if (first.style.white_space == origin.style.white_space) reject_unmodeled.white_space = null;
        if (!std.meta.eql(reject_unmodeled, cascade.Style{})) return error.UnsupportedFirstLetter;
        result.first_letter = .{ .font_px = first.font_px, .style = .{
            .font_family = origin.style.font_family,
            .font_weight = first.style.font_weight,
            .line_height = first.style.line_height,
            .color = first.style.color,
        } };
    }
    inline for (.{ .before, .after }) |target| {
        const generated = try program.computeGeneratedWithScratch(target, element, ancestors, origin, storage.allocator(), scratch_allocator);
        if (generated.style.display != .none) {
            if (generated.style.content) |content| switch (content) {
                .suppressed => {},
                .empty => {
                    if (generated.style.appearance != null) return error.UnsupportedAuthorAppearanceScope;
                    if (generated.style.text_overflow == .ellipsis) return error.UnsupportedTextOverflowScope;
                    if (sizeContainer(generated.style)) return error.UnprovenContainerFrame;
                    @field(result, @tagName(target)) = generated.style;
                },
                .unrepresented => return error.UnsupportedGeneratedBox,
            };
        }
    }
    return result;
}

const fragment_html: cascade.Element = .{ .tag = "html", .root = true };
const fragment_body: cascade.Element = .{ .tag = "body" };

/// The source-backed parser does not materialize implied ancestors. For
/// standalone fragments, project their selectors/inherited context without
/// changing authored node indices, compositor insets, or adding boxes.
const ImpliedShell = enum { none, html_only, html_and_body };

fn impliedShell(doc: dom.Document) ImpliedShell {
    var shell: ImpliedShell = .html_and_body;
    for (doc.nodes) |node| {
        if (node.kind != .element or node.parent != null) continue;
        if (dom.eq(node.value, "html")) return .none;
        if (dom.eq(node.value, "body")) shell = .html_only;
    }
    return shell;
}

const State = struct {
    computed: cascade.Computed = .{},
    owner: ?usize = null,
    color: ?cascade.Color = null,
    // UA text defaults are only presentation, not authored cascade input.
    ua_text_color: ?cascade.Color = null,
    ws: ?cascade.WhiteSpace = null,
    turkic_case: bool = false,
    latin_title_case: bool = true,
    english_default_latin: bool = false,
    hidden: bool = false,
    paint_clipped: bool = false,
    /// Descendants remain indexed for selectors, but a closed single select's
    /// option labels do not generate normal document-flow fragments.
    select_subtree: bool = false,
    select_label: ?[]const u8 = null,
    disabled: bool = false,
    button: bool = false,
    /// Only immediate children become flex items.
    flex_parent: bool = false,
    admitted_flex_parent: ?usize = null,
    grid_parent: ?usize = null,
    within_flex_item: bool = false,
    /// The direct ordinary chain is provisional until the layout owner checks every emitted child.
    owned_auto_flex_host: ?usize = null,
    positioned_parent: ?usize = null,
    mixed_size: bool = false,
};

const inline_block_line = @import("inline_block_line.zig");

// Actual inline formatting for an ordinary, definite-width block with a
// run of fixed-size inline-blocks. Measured child lines stay in the
// independent flow root; only the last normal-flow baseline contributes
// to outer inline alignment. Empty atoms use the bottom margin edge.
const AtomicInlineStage = struct {
    const cap = 16;
    owner: usize,
    width_64: u32,
    height: u32,
    borders: layout.Insets,
    len: usize,
    members: [cap]Member,
    measured: inline_block_line.Geometry,

    const Member = struct {
        node: u16,
        background: ?cascade.Color,
        text: ?*const ChildText = null,
    };
    const ChildText = struct {
        const max_units = 96;
        label_buf: [max_units]u8 = undefined,
        len: usize = 0,
        lines: [8]layout.Line = undefined,
        num_lines: usize = 0,
        draw: [max_units]PositionedAsciiGlyph = undefined,
        color: ?cascade.Color = null,

        fn measure(out: *ChildText, source: []const u8, id: u32, width: u32, height: u32, computed: cascade.Computed, provider: TextMetricsProvider, allow_ahem: bool) !?u32 {
            const style = computed.style;
            if (style.direction == .rtl or (style.white_space orelse .normal) != .normal or
                (style.text_align != null and style.text_align != .left and style.text_align != .start) or
                style.text_align_last != null or (style.overflow_wrap != null and style.overflow_wrap != .normal) or
                (style.text_wrap_mode != null and style.text_wrap_mode != .wrap) or
                (style.text_wrap_style != null and style.text_wrap_style != .auto)) return error.UnsupportedAtomicInlineScope;
            // Deterministic ASCII only: no entities, shaping across markup,
            // letter grouping outside the trusted provider or ligature split.
            for (source) |c| if (!std.ascii.isAlphabetic(c) and !std.ascii.isDigit(c) and
                c != ' ' and c != '\t' and c != '\r' and c != '\n' and c != 0x0c)
                return error.UnsupportedAtomicInlineScope;
            var normalized: Span = .{ .start = 0, .len = 0 };
            try normalize(&out.label_buf, &normalized, source, .normal, true, null);
            out.len = normalized.len;
            if (out.len != 0 and out.label_buf[out.len - 1] == ' ') out.len -= 1;
            if (out.len == 0) return null;
            const label = out.label_buf[0..out.len];
            out.color = style.color;
            var metrics = try resolveTrustedMetrics(provider, computed, label, false, allow_ahem);
            if (metrics.face.tight_cell_ink) {
                // Ahem has certified cell-confined, unsubstituted advances.
                // Use the ordinary line kernel so word breaks, heights and
                // last normal-flow baseline are taken from the actual lines.
                if (metrics.face.face_id != 3 or !allow_ahem or !metrics.canFitInkInLine())
                    return error.UnsupportedAtomicInlineScope;
                const native_strut = metrics.strutExtents() orelse return error.UnsupportedAtomicInlineScope;
                const stock_strut = try measuredAtomicStrut(metrics);
                if (native_strut[0] != stock_strut.above or native_strut[1] != stock_strut.below or
                    metrics.advanceY() % unit != 0)
                    return error.UnsupportedAtomicInlineScope;
                var geometry: [1]layout.Box = undefined;
                const res = try layout.layout(&.{.{ .id = id, .text = label, .font = &metrics, .content_width = width }}, .{ .width = width, .height = height, .outer = 0, .padding = 0, .gap = 0 }, &geometry, &out.lines);
                if (res.lines_written == 0 or res.lines_written > out.lines.len or
                    (res.document_height_64 orelse res.document_height * unit) > height * unit)
                    return error.UnsupportedAtomicInlineScope;
                out.num_lines = res.lines_written;
                for (out.lines[0..out.num_lines]) |ln| {
                    const f = ln.font orelse return error.UnsupportedAtomicInlineScope;
                    if (f.x_64 != 0 or f.advance_64 > width * unit or f.baseline_64 < 0 or f.baseline_64 > height * unit)
                        return error.UnsupportedAtomicInlineScope;
                    var pen: u32 = 0;
                    for (ln.byte_start..ln.byte_end) |j| {
                        const advance = metrics.face.advance(label[j]);
                        if (advance == 0) return error.UnsupportedAtomicInlineScope;
                        out.draw[j] = .{ .layout_advance_64 = advance, .draw_pen_65536 = pen * 1024 };
                        pen += advance;
                    }
                    if (pen != f.advance_64) return error.UnsupportedAtomicInlineScope;
                }
            } else {
                // General pinned stock faces are admitted here for just one
                // whole shaped line, with unambiguous fit. Fractional line
                // draws use the positions from that same native witness.
                const position = provider.position_local_ascii orelse provider.position_ascii orelse return error.UnsupportedAtomicInlineScope;
                const shaped = position(provider.ctx, .{
                    .family = style.font_family,
                    .font_px = computed.font_px,
                    .weight = weightFor(computed),
                    .text = label,
                    .ligatures = style.font_variant_ligatures orelse .normal,
                    .features = usedFontFeatures(computed),
                    .measure_positioned_inline_ink = true,
                }, out.draw[0..out.len]) orelse return error.UnsupportedAtomicInlineScope;
                if (shaped.face_id != metrics.face.face_id or (shaped.face_id != 1 and shaped.face_id != 2))
                    return error.UnsupportedAtomicInlineScope;
                const ink = shaped.positioned_inline_ink orelse return error.UnsupportedAtomicInlineScope;
                metrics = try metricsWithLineHeight(computed, shaped);
                const strut = try measuredAtomicStrut(metrics);
                if (strut.above < ink.above or strut.below < ink.below or metrics.advanceY() > height * unit or ink.right > width * unit)
                    return error.UnsupportedAtomicInlineScope;
                var advance: u32 = 0;
                for (out.draw[0..out.len]) |glyph| {
                    if (glyph.layout_advance_64 == 0 or @as(u64, glyph.draw_pen_65536) > @as(u64, width) * 65536 or glyph.substitute_glyph != 0)
                        return error.UnsupportedAtomicInlineScope;
                    advance = std.math.add(u32, advance, glyph.layout_advance_64) catch return error.UnsupportedAtomicInlineScope;
                }
                if (advance > width * unit) return error.UnsupportedAtomicInlineScope;
                out.num_lines = 1;
                out.lines[0] = .{ .node_id = id, .byte_start = 0, .byte_end = out.len, .rect = .{ .x = 0, .y = 0, .width = layout.ceilPx(advance), .height = layout.ceilPx(metrics.advanceY()) }, .font = .{ .face_id = metrics.face.face_id, .font_px = metrics.font_px, .baseline_64 = strut.above, .x_64 = 0, .advance_64 = advance, .top_64 = 0, .line_height_64 = metrics.advanceY() } };
            }
            const last = out.lines[out.num_lines - 1].font.?.baseline_64;
            if (last < 0 or last > height * unit) return error.UnsupportedAtomicInlineScope;
            return @intCast(last);
        }

        fn publish(self: *const ChildText, frame: *Frame, i: usize, x_64: u32, y_64: u32) !void {
            const start = frame.used;
            const line_start = frame.result.lines_written;
            if (self.len > frame.labels.len - start or self.num_lines > frame.lines.len - line_start)
                return error.InputLimit;
            @memcpy(frame.labels[start..][0..self.len], self.label_buf[0..self.len]);
            for (self.lines[0..self.num_lines], line_start..) |ln, j| {
                var line = ln;
                var f = line.font orelse unreachable;
                f.x_64 += x_64;
                f.top_64 += y_64;
                f.baseline_64 += y_64;
                line.font = f;
                const v: layout.VerticalGeometry = .{ .y_64 = f.top_64, .height_64 = f.line_height_64 };
                line.rect = v.toRect(f.x_64 / unit, layout.ceilPx(f.x_64 % unit + f.advance_64));
                frame.lines[j] = line;
                for (line.byte_start..line.byte_end) |k| {
                    const draw = self.draw[k].draw_pen_65536;
                    frame.glyph_origins_64[start + k] = f.x_64 + draw / 1024;
                    frame.glyph_draw_sub64[start + k] = @intCast(draw % 1024);
                }
            }
            frame.spans[i] = .{ .start = start, .len = self.len };
            frame.boxes[i].color = self.color;
            frame.boxes[i].geometry.line_count = self.num_lines;
            frame.result.lines_written += self.num_lines;
            frame.used += self.len;
        }
    };
    const unit = layout.subpixels_per_px;

    fn structure(doc: dom.Document, parent: usize) bool {
        var children: usize = 0;
        var i = parent + 1;
        while (i < doc.nodes.len and isDescendant(doc, i, parent)) : (i += 1) {
            const n = doc.nodes[i];
            if (n.parent != @as(u16, @intCast(parent))) return false;
            if (n.kind == .text and dom.trim(n.value).len == 0) continue;
            if (n.kind != .element or !dom.eq(n.value, "span")) return false;
            children += 1;
            if (i + 1 < doc.nodes.len and doc.nodes[i + 1].parent == @as(u16, @intCast(i))) {
                if (doc.nodes[i + 1].kind != .text) return false;
                i += 1;
            }
        }
        return children != 0 and children <= cap;
    }

    fn clearText(s: *cascade.Style) void {
        // These can be inherited, but cannot paint an empty atom. Parent
        // line formation is certified separately against actual metrics.
        s.color = null;
        s.direction = null;
        s.white_space = null;
        s.overflow_wrap = null;
        s.text_wrap_style = null;
        s.text_wrap_mode = null;
        s.text_align = null;
        s.text_align_last = null;
        s.font_weight = null;
        s.font_family = null;
        s.font_size = null;
        s.line_height = null;
    }

    fn margin(value: ?cascade.MarginLength) ?u32 {
        return switch (value orelse return 0) {
            .px => |px| if (px >= 0 and px <= 2048) @as(u32, @intCast(px)) * unit else null,
            .px64 => |px| if (px >= 0 and px <= 2048 * unit) @as(u32, @intCast(px)) else null,
            else => null,
        };
    }

    fn prepare(s: *AtomicInlineStage, owner: usize, parent: usize, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, parent_computed: cascade.Computed, implied: ImpliedShell, css_storage: std.mem.Allocator, scratch: std.mem.Allocator, provider: TextMetricsProvider, allow_ahem: bool) !bool {
        const p = parent_computed.style;
        if (!structure(doc, parent) or p.width == null or p.width.? != .px or p.width.?.px == 0 or p.width.?.px > 2048 or
            (p.display != null and p.display != .block) or p.direction == .rtl or
            (p.text_align != null and p.text_align != .start and p.text_align != .left) or
            p.text_align_last != null or (p.white_space orelse .normal) != .normal or
            (p.text_wrap_mode != null and p.text_wrap_mode != .wrap) or
            (p.text_wrap_style != null and p.text_wrap_style != .auto))
            return false;
        // Clear only the explicitly bounded ordinary parent fields.
        var unsupported = p;
        clearText(&unsupported);
        unsupported.width = null;
        unsupported.display = null;
        const fixed_parent_height = if (p.height == null) null else fixedHeight(p.height) orelse return false;
        if (fixed_parent_height) |h| if (h == 0 or h > 2048) return false;
        unsupported.height = null;
        s.borders = .{};
        if (p.borders) |spec| {
            const edges = resolveBorderEdges(spec, p.color orelse cascade.systemRgb(.canvas_text, .light));
            for ([_]BorderEdge{ edges.top, edges.right, edges.bottom, edges.left }) |edge| {
                if (edge.width > 64 or (edge.width != 0 and (edge.style != .solid or
                    edge.color == null or edge.color.?.a != 255))) return false;
            }
            s.borders = edges.widths();
            unsupported.borders = null;
        }
        unsupported.background_color = null;
        if (unsupported.background_clip == .border_box) unsupported.background_clip = null;
        unsupported.margin_top = null;
        unsupported.margin_bottom = null;
        // The ordinary parent remains in normal block flow. A shorthand's
        // explicit horizontal zeros don't move its used inline origin.
        if (!cascade.MarginLength.isZero(p.margin_left) or !cascade.MarginLength.isZero(p.margin_right)) return false;
        unsupported.margin_left = null;
        unsupported.margin_right = null;
        if (p.background_color != null and p.background_color.?.a != 255) return false;
        _ = margin(p.margin_top) orelse return false;
        _ = margin(p.margin_bottom) orelse return false;
        if (!std.meta.eql(unsupported, cascade.Style{})) return false;

        const metrics = resolveTrustedMetrics(provider, parent_computed, "A ", false, allow_ahem) catch return false;
        if (metrics.line_height_64 == null) return false;
        // Share the established stock Blink integer-strut calibration,
        // recovering the baseline from a tall, baseline-aligned probe.
        const strut = try measuredAtomicStrut(metrics);
        const space = metrics.face.advance(' ');
        if (space == 0) return false;

        s.owner = owner;
        s.width_64 = p.width.?.px * unit;
        s.len = 0;
        var atoms: [cap]inline_block_line.Atom = undefined;
        var pending_space = false;
        var i = parent + 1;
        while (i < doc.nodes.len and isDescendant(doc, i, parent)) : (i += 1) {
            const n = doc.nodes[i];
            if (n.kind == .text) {
                pending_space = s.len != 0 and (pending_space or n.value.len != 0);
                continue;
            }
            const attrs = indexes[i].element orelse return false;
            // No inline handlers, identity/pointer controls, non-HTML
            // namespaces or presentation attributes enter this paint-only
            // closed cohort. CSS selectors still see actual attributes.
            for (attrs.attributes) |attr| {
                if (!isAny(attr.name, &.{ "id", "class", "style" })) return false;
            }
            var g: GeneratedBoxes = .{};
            const computed = try compute(sheet, doc, indexes, i, parent_computed, css_storage, scratch, implied, &g, null);
            const style = computed.style;
            const h = fixedHeight(style.height) orelse return false;
            if (style.display != .inline_block or style.width == null or style.width.? != .px or
                style.width.?.px == 0 or style.width.?.px > 2048 or h == 0 or h > 2048 or g.active() or g.first_letter != null or
                (style.vertical_align orelse .baseline) != .baseline or
                (style.background_color != null and style.background_color.?.a != 255))
                return false;
            var other = style;
            clearText(&other);
            other.display = null;
            other.width = null;
            other.height = null;
            other.margin_left = null;
            other.margin_right = null;
            other.margin_top = null;
            other.margin_bottom = null;
            other.vertical_align = null;
            other.background_color = null;
            if (other.background_clip == .border_box) other.background_clip = null;
            if (!std.meta.eql(other, cascade.Style{})) return false;
            const member = s.len;
            s.members[member] = .{ .node = @intCast(i), .background = style.background_color };
            var baseline: ?u32 = null;
            if (i + 1 < doc.nodes.len and doc.nodes[i + 1].parent == @as(u16, @intCast(i))) {
                const label = doc.nodes[i + 1].value;
                // Child text and all metrics must outlive premeasurement;
                // this is the same proof arena as the staged row.
                if (dom.trim(label).len != 0) {
                    const text = try css_storage.create(ChildText);
                    text.* = .{};
                    baseline = text.measure(label, @intCast(i + 1), style.width.?.px, h, computed, provider, allow_ahem) catch return false;
                    if (baseline != null) s.members[member].text = text;
                }
                i += 1;
            }
            atoms[member] = .{ .width = style.width.?.px * unit, .height = h * unit, .last_line_baseline = baseline, .gap_before = if (pending_space) space else 0, .margin = .{ .start = margin(style.margin_left) orelse return false, .end = margin(style.margin_right) orelse return false, .before = margin(style.margin_top) orelse return false, .after = margin(style.margin_bottom) orelse return false } };
            pending_space = false;
            s.len += 1;
        }
        s.measured = .{};
        inline_block_line.layout(s.width_64, strut, atoms[0..s.len], &s.measured) catch return false;
        // Existing normal flow consumes integral fixed block heights. Preserve
        // the actual measured fractional x and child y separately at paint.
        if (s.measured.used_height == 0 or s.measured.used_height % unit != 0) return false;
        s.height = fixed_parent_height orelse s.measured.used_height / unit;
        // This scope has no visible line overflow outside a fixed parent,
        // including extra line strut or trailing margins.
        if (s.measured.used_height > s.height * unit) return false;
        return true;
    }

    fn publish(self: *const AtomicInlineStage, frame: *Frame, opt: layout.Options) !void {
        const marker = frame.boxes[self.owner];
        const m = marker.geometry;
        if (m.actionable or m.line_count != 0 or m.continuations != null)
            return error.UnsupportedAtomicInlineScope;
        const inline_edges = (self.borders.left + self.borders.right) * unit;
        const block_edges = (self.borders.top + self.borders.bottom) * unit;
        const mh = m.horizontal orelse layout.HorizontalGeometry{ .x_px64 = m.rect.x * unit, .width_px64 = m.rect.width * unit, .content_px64 = m.rect.width * unit -| inline_edges };
        const mv = m.precise orelse layout.VerticalGeometry.fromRect(m.rect);
        if (mh.content_px64 != self.width_64 or mh.width_px64 != self.width_64 + inline_edges or
            mv.height_64 != self.height * unit + block_edges or
            frame.result.boxes_written + self.len > frame.boxes.len)
            return error.UnsupportedAtomicInlineScope;
        const first = frame.result.boxes_written;
        for (self.members[0..self.len], self.measured.rects[0..self.len], first..) |member, r, i| {
            const id = @as(u32, member.node) + 1;
            const v: layout.VerticalGeometry = .{ .y_64 = mv.y_64 + self.borders.top * unit + r.y, .height_64 = r.height };
            const h: layout.HorizontalGeometry = .{ .x_px64 = mh.x_px64 + self.borders.left * unit + r.x, .width_px64 = r.width, .content_px64 = r.width };
            const projected = h.project(v);
            const live = layout.clipVertical(projected, v.optional(), opt.height, opt.scroll_y);
            // Appending after unrelated boxes preserves paint only when they
            // cannot intersect this proven bounded cohort. Shadows, outlines
            // and new formatting contexts are already guarded by caller.
            for (frame.boxes[0..first], 0..) |other, j| {
                if (j != self.owner and intersects(other.geometry.rect, projected))
                    return error.UnsupportedAtomicInlineScope;
            }
            frame.boxes[i] = .{
                .geometry = .{ .id = id, .rect = projected, .visible = if (live) |c| c.rect else null, .precise = v.optional(), .horizontal = if (h.x_px64 % unit == 0 and h.width_px64 % unit == 0) null else h, .visible_precise = if (live) |c| c.precise else null, .actionable = false, .first_line = frame.result.lines_written, .line_count = 0 },
                .color = null,
                .source_node = id,
                .control = false,
                .disabled = false,
                .background_color = member.background,
                .paint_order = marker.paint_order,
            };
            frame.spans[i] = .{ .start = frame.used, .len = 0 };
            if (member.text) |text| try text.publish(frame, i, h.x_px64, v.y_64);
        }
        frame.result.boxes_written += self.len;
    }
};

fn emptyInlineStaticPositionCohort(doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, owner: usize, owner_style: cascade.Computed, implied: ImpliedShell, cascade_arena: std.mem.Allocator, scratch: std.mem.Allocator) !bool {
    const host = owner_style.style;
    if ((host.display != null and host.display != .block) or host.position != .relative or
        host.width == null or host.width.? != .px or fixedHeight(host.height) == null or
        (host.white_space orelse .normal) != .normal or host.hasColumns() or host.direction == .rtl or
        (host.overflow_x orelse .visible) != .visible or (host.overflow_y orelse .visible) != .visible or
        percentagePaddingFor(host).any() or hasTranslation(host) or (host.opacity orelse 1) != 1 or
        (host.float orelse .none) != .none or (host.clear orelse .none) != .none or host.contain != null)
        return false;
    var members: usize = 0;
    for (doc.nodes[owner + 1 ..], owner + 1..) |n, i| {
        if (!isDescendant(doc, i, owner)) break;
        if (n.parent != @as(u16, @intCast(owner))) continue;
        if (n.kind == .text and dom.trim(n.value).len == 0) continue;
        if (n.kind != .element or members == 16) return false;
        var generated: GeneratedBoxes = .{};
        const member = try compute(sheet, doc, indexes, i, owner_style, cascade_arena, scratch, implied, &generated, null);
        if (member.style.position != .absolute or generated.active() or generated.first_letter != null)
            return false;
        members += 1;
    }
    return members != 0;
}

fn measuredAtomicStrut(metrics: layout.TextMetrics) !inline_block_line.Strut {
    const unit = layout.subpixels_per_px;
    const used_y = metrics.advanceY();
    const asc: i64 = @intCast((metrics.face.ascent_64 + unit / 2) / unit * unit);
    const d: i64 = @intCast((metrics.face.descent_64 + unit / 2) / unit * unit);
    const baseline = @divFloor(asc + @divFloor(@as(i64, used_y) - asc - d, 2), unit) * unit;
    if (baseline < 0 or baseline > used_y) return error.UnsupportedAtomicInlineScope;
    return .{ .above = @intCast(baseline), .below = used_y - @as(u32, @intCast(baseline)) };
}

const Plan = struct {
    inline_bands_anchor: ?u16 = null,
    inline_underline_anchor: ?u16 = null,
    orthogonal_overlay: ?OrthogonalOverlayPlan = null,
    flow_parent: ?usize = null,
    id: u32,
    generated: bool = false,
    anonymous_body: bool = false,
    first_letter: ?cascade.Computed = null,
    flow_root: bool = false,
    overflow_hidden_bfc: bool = false,
    paint_containment: bool = false,
    auto_visibility: bool = false,
    intrinsic_height: u32 = 0,
    color: ?cascade.Color,
    block: bool,
    disabled: bool,
    white_space: layout.WhiteSpace,
    style: cascade.Style,
    border_edges: ?BorderEdges = null,
    flex_row: ?layout.FlexRow = null,
    grid_template: ?layout.GridTemplate = null,
    grid_item: ?layout.grid.Item = null,
    grid_owner: ?usize = null,
    columns: ?layout.multicol.Columns = null,
    flex_item: bool = false,
    admitted_flex_owner: ?usize = null,
    fit_auto_scroll: bool = false,
    passive_flex_rule: bool = false,
    primary_flex_row: bool = false,
    proven_nav_row: bool = false,
    capped_nested_row: bool = false,
    fixed_nested_row: bool = false,
    max_content_toolbar: bool = false,
    fixed_intrinsic_flex: bool = false,
    owned_intrinsic_row: bool = false,
    owned_intrinsic_inner: bool = false,
    /// Scoped in-flow grid container with no current relative displacement.
    /// Its author relative positioning remains intact.
    owned_zero_offset_grid: bool = false,
    owned_relative_title: bool = false,
    /// Positive z-index on an intake-proved static item of a source-owned
    /// intrinsic row. Kept on its authored style and staged as a group.
    owned_flex_stack: bool = false,
    flex_main_scrollable: ?bool = null,
    navigation_href: ?[]const u8 = null,
    clipped_action_name: ?[]const u8 = null,
    svg_picture: ?*const svg_shapes.Picture = null,
    replaced_block_size: ?html_image.Size = null,
    terminal_block_height_64: ?u32 = null,
    inline_svg_child: ?usize = null,
    fixed_block_svg: bool = false,
    inline_svg_line: ?InlineSvgLine = null,
    anonymous_flex_text: bool = false,
    solitary_inline_grid: bool = false,
    blockified_grid_text: bool = false,
    blockified_legacy_inline_atomic: bool = false,
    grid_item_at_start: bool = false,
    clipped_initial_indent: ?i32 = null,
    clipped_control_label: bool = false,
    closed_select: bool = false,
    paint_font_px: f64 = cascade.initial_font_px,
    paint_root_font_px: f64 = cascade.initial_font_px,
    positioned_parent: ?usize = null,
    static_position_parent: ?usize = null,
    inline_static_block_start: bool = false,
};

fn addPlan(plans: *[layout.max_blocks]Plan, count: *usize, index: usize, state: State, button: bool, authored_style: cascade.Style) !usize {
    var style = authored_style;
    style.overflow_wrap = state.computed.style.overflow_wrap;
    style.text_wrap_style = state.computed.style.text_wrap_style;
    if (count.* == plans.len) return error.InputLimit;
    const slot = count.*;
    plans[slot] = .{
        .id = @intCast(index + 1),
        .color = state.color orelse state.ua_text_color,
        .block = button,
        .disabled = button and state.disabled,
        .white_space = switch (state.ws orelse .normal) {
            .normal => .normal,
            .nowrap => .nowrap,
            .pre => .pre,
            .pre_wrap => .pre_wrap,
            .pre_line => .pre_line,
            .break_spaces => .break_spaces,
        },
        .style = style,
        .paint_font_px = state.computed.font_px,
        .paint_root_font_px = state.computed.root_font_px orelse cascade.initial_font_px,
        .border_edges = if (style.borders) |borders| resolveBorderEdges(
            borders,
            state.color orelse state.ua_text_color orelse cascade.systemRgb(.canvas_text, .light),
        ) else null,
    };
    count.* += 1;
    return slot;
}

fn noPointerAction(original: layout.Box) layout.Box {
    var projected = original;
    projected.actionable = false;
    return projected;
}

fn bodyInlinePlan(plans: *[layout.max_blocks]Plan, count: *usize, active: *?usize, index: usize, body: State) !usize {
    if (active.*) |slot| return slot;
    const slot = try addPlan(plans, count, index, body, false, .{});
    plans[slot].anonymous_body = true;
    plans[slot].style.direction = body.computed.style.direction;
    active.* = slot;
    return slot;
}

fn ownerComputed(plan: Plan, states: []const State, body: State) cascade.Computed {
    return if (plan.anonymous_body) body.computed else states[plan.id - 1].computed;
}

fn addGeneratedPlan(plans: *[layout.max_blocks]Plan, count: *usize, index: usize, after: bool, style: cascade.Style) !void {
    if (hiddenVisibility(style)) return error.UnsupportedVisibilityScope;
    if (count.* == plans.len) return error.InputLimit;
    if (style.hasCornerPaint()) return error.UnsupportedCornerPaintScope;
    const width = style.width orelse return error.UnsupportedGeneratedBox;
    if (width != .px or width.px == 0 or (fixedHeight(style.height) orelse 0) == 0 or style.background_color == null or style.display != .block)
        return error.UnsupportedGeneratedBox;
    // Do not accidentally give the generated box any unsupported effect.
    var rest = style;
    rest.width = null;
    rest.height = null;
    rest.background_color = null;
    if (hasBoxStyle(rest) or style.isolation == .isolate or clipTag(style.clip_path) == .empty_border_box or (style.opacity orelse 1) != 1 or style.text_decoration_line == .underline)
        return error.UnsupportedGeneratedBox;
    const ordinal: u32 = @intCast(index + 1);
    plans[count.*] = .{
        .id = (@as(u32, 1) << 31) | (ordinal << 1) | @intFromBool(after),
        .generated = true,
        .color = null,
        .block = false,
        .disabled = false,
        .white_space = .normal,
        .style = style,
    };
    count.* += 1;
}

fn clipTag(value: ?cascade.ClipPath) ?std.meta.Tag(cascade.ClipPath) {
    const clip = value orelse return null;
    return std.meta.activeTag(clip);
}

fn polygonOverlayCandidate(before: cascade.Style, host: cascade.Style, allow: bool) !OrthogonalOverlayPlan {
    if (!allow or before.position != .absolute or before.display != .block or before.content != .empty or
        before.width != null or before.z_index != null or before.isolation == .isolate or before.left == null or before.right == null or
        before.bottom == null or before.top == null or before.left.? != .px or before.right.? != .px or before.bottom.? != .px or before.top.? != .px or
        before.left.?.px != 0 or before.right.?.px != 0 or before.bottom.?.px != 0 or (before.opacity orelse 1) != 1 or hiddenVisibility(before) or
        host.position != .relative or (host.display orelse .block) != .block or host.z_index != null or host.isolation == .isolate or
        (host.opacity orelse 1) != 1 or hiddenVisibility(host) or
        (host.overflow_x orelse .visible) != .visible or (host.overflow_y orelse .visible) != .visible or
        host.hasCornerPaint() or hasPhysicalBorder(host) or hasTranslation(host) or
        host.box_shadow != null or host.outline_style != null or hasBackgroundImage(host) or percentagePaddingFor(host).any() or
        !std.meta.eql(paddingFor(host, 0) orelse layout.Insets{}, layout.Insets{})) return error.UnsupportedClipPathGeometry;
    const color = before.background_color orelse return error.UnsupportedClipPathGeometry;
    const top = before.top.?.px;
    const height = fixedHeight(before.height) orelse return error.UnsupportedClipPathGeometry;
    const host_height = fixedHeight(host.height) orelse return error.UnsupportedClipPathGeometry;
    if (top > 0 or top < -1 or @as(i64, height) + top != host_height or color.a != 255) return error.UnsupportedClipPathGeometry;

    var rest = before;
    rest.position = null;
    rest.height = null;
    rest.background_color = null;
    rest.clip_path = null;
    if (hasBoxStyle(rest) or rest.clip != null or rest.filter != null or
        rest.text_decoration_line == .underline or (rest.overflow_x orelse .visible) != .visible or
        (rest.overflow_y orelse .visible) != .visible) return error.UnsupportedClipPathGeometry;

    return .{ .shape = before.clip_path.?.polygon, .color = color, .top = top, .height = height };
}

fn solePlainInlineAnchor(doc: dom.Document, parent: usize, anchor: usize) bool {
    if (anchor + 1 >= doc.nodes.len or doc.nodes[anchor + 1].kind != .text or
        doc.nodes[anchor + 1].parent != @as(u16, @intCast(anchor))) return false;
    const mark = @as(u16, @intCast(parent));
    if (!dom.eq(doc.nodes[parent].value, "p") or doc.nodes[anchor].parent != mark or
        dom.trim(doc.nodes[anchor + 1].value).len == 0) return false;
    for (doc.nodes[parent + 1 ..], parent + 1..) |child, n| {
        const actual = child.parent orelse break;
        if (actual < mark) break;
        if (actual == mark and n != anchor and !(child.kind == .text and dom.trim(child.value).len == 0)) return false;
        if (actual == anchor and n != anchor + 1) return false;
    }
    return true;
}

fn bandBackgroundSize(raw: []const u8) ![2]f64 {
    var tokens = std.mem.tokenizeAny(u8, raw, " \t\r\n\x0c");
    const first = tokens.next() orelse return error.UnsupportedInlineBandScope;
    const second = tokens.next() orelse return error.UnsupportedInlineBandScope;
    if (tokens.next() != null or first.len < 2 or first[first.len - 1] != '%' or
        second.len < 3 or !std.ascii.endsWithIgnoreCase(second, "px")) return error.UnsupportedInlineBandScope;
    const width = cascade.parseFontNumber(first[0 .. first.len - 1]) orelse return error.UnsupportedInlineBandScope;
    const height = cascade.parseFontNumber(second[0 .. second.len - 2]) orelse return error.UnsupportedInlineBandScope;
    return .{ width / 100, height };
}

fn isDescendant(doc: dom.Document, index: usize, ancestor: usize) bool {
    var parent = doc.nodes[index].parent;
    while (parent) |p| : (parent = doc.nodes[p].parent) {
        if (p == ancestor) return true;
        if (p < ancestor) return false;
    }
    return false;
}

fn resolveBorderEdges(borders: cascade.Borders, current: cascade.Color) BorderEdges {
    var result: BorderEdges = .{};
    inline for (.{ .top, .right, .bottom, .left }) |side| {
        const computed = borders.get(side);
        if (computed.width > 0 and computed.style != .none and computed.style != .hidden) {
            @field(result, @tagName(side)) = .{
                .width = computed.width,
                .style = computed.style,
                .current_color = (computed.style == .groove or computed.style == .ridge or computed.style == .inset or computed.style == .outset) and computed.color == .current_color,
                .color = switch (computed.color) {
                    .rgb => |color| color,
                    .current_color => current,
                    .transparent => null,
                },
            };
        }
    }
    return result;
}

fn hasPhysicalBorder(style: cascade.Style) bool {
    if (style.borders) |borders| return borders.get(.top).width != 0 or borders.get(.right).width != 0 or
        borders.get(.bottom).width != 0 or borders.get(.left).width != 0;
    return (style.border_width orelse 0) != 0;
}

fn gridTracks(allocator: std.mem.Allocator, list: ?cascade.Grid.List) ![]const layout.grid.Track {
    const selected = list orelse return &.{};
    if (selected.expandedLen() == 0) return &.{};
    if (selected.expandedLen() > layout.grid.max_tracks) return error.UnsupportedGridScope;
    const out = try allocator.alloc(layout.grid.Track, selected.expandedLen());
    for (out, 0..) |*track, index| {
        const input = selected.trackAt(index);
        const length: layout.grid.Length = switch (input.unit) {
            .px64 => .{ .px_64 = input.minimum },
            .percent => .{ .percent = input.minimum },
        };
        track.* = if (input.min_content_track)
            .min_content
        else if (input.auto_track)
            (if (input.minimum == 0) .auto else .{ .auto_above = input.minimum })
        else if (input.flex) |factor|
            .{ .flex = .{ .minimum = length, .factor = factor, .minimum_is_auto = input.minimum_is_auto } }
        else if (input.maximum) |maximum|
            .{ .bounded = .{ .minimum = length, .maximum = switch (input.unit) {
                .px64 => .{ .px_64 = maximum },
                .percent => .{ .percent = maximum },
            } } }
        else
            .{ .fixed = length };
    }
    return out;
}

fn shapeUnsupportedInGrid(style: cascade.Style) bool {
    return style.z_index != null or style.hasCornerPaint() or hasTranslation(style);
}

fn gridContentAlignment(value: cascade.JustifyContent, inline_axis: bool) !layout.grid.Alignment {
    return switch (value) {
        .normal, .stretch, .start, .flex_start => .start,
        .end, .flex_end => .end,
        .left => if (inline_axis) .start else error.UnsupportedGridScope,
        .right => if (inline_axis) .end else error.UnsupportedGridScope,
        .center => .center,
        .space_between => .space_between,
        .space_around => .space_around,
        .space_evenly => .space_evenly,
    };
}

fn gridAreaTrackExtent(allocator: std.mem.Allocator, explicit: []const layout.grid.Track, auto_tracks: []const layout.grid.Track, extent: u8) ![]const layout.grid.Track {
    if (explicit.len >= extent) return explicit;
    if (extent > layout.grid.max_tracks or auto_tracks.len > 1) return error.UnsupportedGridScope;
    const expanded = try allocator.alloc(layout.grid.Track, extent);
    @memcpy(expanded[0..explicit.len], explicit);
    for (expanded[explicit.len..], 0..) |*track, i|
        track.* = if (auto_tracks.len == 0) .auto else auto_tracks[i % auto_tracks.len];
    return expanded;
}

fn mapGridTemplate(allocator: std.mem.Allocator, style: cascade.Style, static_visible: bool) !layout.GridTemplate {
    if (style.align_items != null and style.align_items != .normal and style.align_items != .stretch and style.align_items != .center)
        return error.UnsupportedGridScope;
    if (style.grid_template_rows != null and style.grid_template_rows.?.subgrid) return error.UnsupportedGridScope;
    const subgrid_columns = style.grid_template_columns != null and style.grid_template_columns.?.subgrid;
    const justify = style.justify_content orelse .normal;
    const align_content = style.align_content orelse .normal;
    const areas = style.grid_template_areas orelse cascade.Grid.Areas{};
    if (areas.rows != 0 and ((style.grid_template_columns != null and style.grid_template_columns.?.auto_repeat != null) or
        (style.grid_template_rows != null and style.grid_template_rows.?.auto_repeat != null)))
        return error.UnsupportedGridScope;
    const explicit_columns = try gridTracks(allocator, style.grid_template_columns);
    const explicit_rows = try gridTracks(allocator, style.grid_template_rows);
    const auto_rows = try gridTracks(allocator, style.grid_auto_rows);
    const auto_columns = try gridTracks(allocator, style.grid_auto_columns);
    return .{
        .subgrid_columns = subgrid_columns,
        .subgrid_column_gap = if (subgrid_columns and style.column_gap != null and style.column_gap.? == .px) style.column_gap.?.px else null,
        .columns = if (subgrid_columns) explicit_columns else try gridAreaTrackExtent(allocator, explicit_columns, auto_columns, areas.columns),
        .rows = try gridAreaTrackExtent(allocator, explicit_rows, auto_rows, areas.rows),
        .auto_rows = auto_rows,
        .auto_columns = auto_columns,
        .row_repeat = if (style.grid_template_rows) |r| if (r.auto_repeat) |range| .{ .start = range.start, .len = range.len, .collapse = range.collapse } else null else null,
        .column_repeat = if (style.grid_template_columns) |c| if (c.auto_repeat) |range| .{ .start = range.start, .len = range.len, .collapse = range.collapse } else null else null,
        .mode = switch (style.grid_auto_flow orelse .row) {
            .row => .row_sparse,
            .column => .column_sparse,
            .row_dense => .row_dense,
            .column_dense => .column_dense,
        },
        .stretch_rows = align_content == .normal or align_content == .stretch,
        .stretch_columns = justify == .normal or justify == .stretch,
        .align_rows = try gridContentAlignment(align_content, false),
        .align_columns = try gridContentAlignment(justify, true),
        .allow_visible_overflow = static_visible and style.box_shadow == null and
            (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible,
        .row_gap = style.row_gap orelse 0,
        .column_gap = style.flexGridColumnGap(),
        .justify_items_at_start = style.justify_items == .start,
        .justify_items_at_center = style.justify_items == .center,
        .align_items_at_center = style.align_items == .center,
    };
}

fn gridAuthoredLine(source: ?cascade.Grid.Line, parent: ?cascade.Grid.List, areas: ?cascade.Grid.Areas, inline_axis: bool, startward: bool) !layout.grid.Line {
    return switch (source orelse .auto) {
        .auto => .auto,
        .line => |n| .{ .positive = n },
        .from_end => |n| .{ .from_end = n },
        .span => |n| .{ .span = n },
        .named => |name| name: {
            if (areas) |specified| if (specified.rows != 0) {
                // Subgrid names also depend on the inherited parent span,
                // which is not established by this mapped child style.
                if (parent != null and parent.?.subgrid) return error.UnsupportedGridScope;
                break :name .{ .positive = specified.resolve(parent, name, inline_axis, startward) orelse return error.UnsupportedGridScope };
            };
            break :name .{ .positive = (parent orelse return error.UnsupportedGridScope).resolveName(name, startward) orelse return error.UnsupportedGridScope };
        },
    };
}

fn gridSelfAlignment(specified: ?cascade.AlignSelf, inline_axis: bool) !?layout.GridItemAlignment {
    return switch (specified orelse .auto) {
        .auto => null,
        .normal, .stretch => .stretch,
        .center => .center,
        .start => if (inline_axis) .start else error.UnsupportedGridScope,
        else => error.UnsupportedGridScope,
    };
}

fn mapGridItem(style: cascade.Style, container: cascade.Style) !layout.grid.Item {
    if ((style.order orelse 0) != 0) return error.UnsupportedGridScope;
    _ = try gridSelfAlignment(style.align_self, false);
    _ = try gridSelfAlignment(style.justify_self, true);
    return .{ .authored = .{
        .row_start = try gridAuthoredLine(style.grid_row_start, container.grid_template_rows, container.grid_template_areas, false, true),
        .row_end = try gridAuthoredLine(style.grid_row_end, container.grid_template_rows, container.grid_template_areas, false, false),
        .column_start = try gridAuthoredLine(style.grid_column_start, container.grid_template_columns, container.grid_template_areas, true, true),
        .column_end = try gridAuthoredLine(style.grid_column_end, container.grid_template_columns, container.grid_template_areas, true, false),
    } };
}

fn mapFlexRow(style: cascade.Style) !layout.FlexRow {
    const direction = style.flex_direction orelse .row;
    const vertical = direction == .column or direction == .column_reverse;
    const wrapping = style.flex_wrap orelse .nowrap;
    const justification = style.justify_content orelse .normal;
    if (wrapping == .wrap_reverse and (style.align_items == .start or style.align_items == .end or
        style.align_items == .self_start or style.align_items == .self_end))
        return error.UnsupportedFlexAlignment;
    return .{
        .direction = switch (direction) {
            .row => .row,
            .row_reverse => .row_reverse,
            .column => .column,
            .column_reverse => .column_reverse,
        },
        .wrap = wrapping != .nowrap,
        .wrap_reverse = wrapping == .wrap_reverse,
        .align_content = if (style.align_content) |value| switch (value) {
            .normal, .stretch => .stretch,
            .flex_start => .start,
            .flex_end => .end,
            .start, .left => if (wrapping == .wrap_reverse) .end else .start,
            .end, .right => if (wrapping == .wrap_reverse) .start else .end,
            .center => .center,
            .space_between => .space_between,
            .space_around => .space_around,
            .space_evenly => .space_evenly,
        } else null,
        .justify_physical = justification == .start or justification == .end or justification == .left or justification == .right,
        .column_gap = style.flexGridColumnGap(),
        .row_gap = style.row_gap orelse 0,
        .justify = switch (justification) {
            .normal, .start, .flex_start, .left, .stretch => .start,
            .end, .flex_end => .end,
            .right => if (vertical) .start else .end,
            .center => .center,
            .space_between => .space_between,
            .space_around => .space_around,
            .space_evenly => .space_evenly,
        },
        .alignment = switch (style.align_items orelse .normal) {
            .normal, .stretch => .stretch,
            .start, .flex_start, .self_start => .start,
            .end, .flex_end, .self_end => .end,
            .center => .center,
            .baseline => if (vertical or wrapping == .wrap_reverse) return error.UnsupportedFlexAlignment else .baseline,
        },
    };
}

fn mapFlexItem(style: cascade.Style) !?layout.FlexSizing {
    if (style.flex_basis == null and style.flex_grow == null and style.flex_shrink == null and
        style.order == null and style.align_self == null) return null;
    return .{
        .basis = if (style.flex_basis) |basis| switch (basis) {
            .auto => .auto,
            .content => .content,
            .px => |value| .{ .px = value },
            .percent => |value| .{ .percent = value },
        } else .auto,
        .grow = style.flex_grow orelse 0,
        .shrink = style.flex_shrink orelse 1,
        .order = style.order orelse 0,
        .alignment_override = if (style.align_self) |alignment| switch (alignment) {
            .auto => null,
            .normal, .stretch => .stretch,
            .start, .flex_start, .self_start => .start,
            .end, .flex_end, .self_end => .end,
            .center => .center,
            .baseline => .baseline,
        } else null,
    };
}

fn hasVerticalMargin(style: cascade.Style) bool {
    return authoredMarginMayMove(style.margin_top) or authoredMarginMayMove(style.margin_bottom);
}

fn authoredMarginMayMove(value: ?cascade.MarginLength) bool {
    const length = value orelse return false;
    return length != .auto and !cascade.MarginLength.isZero(length);
}

fn marginIsAuto(value: ?cascade.MarginLength) bool {
    return if (value) |length| length == .auto else false;
}

fn marginIsNegative(value: ?cascade.MarginLength) bool {
    return switch (value orelse return false) {
        .px, .px64, .percent => |n| n < 0,
        .auto, .cqw => false,
    };
}

fn marginPercent(value: ?cascade.MarginLength) i32 {
    return switch (value orelse return 0) {
        .percent => |percent| percent,
        else => 0,
    };
}

fn nonPercentMargin(value: ?cascade.MarginLength) i32 {
    return switch (value orelse return 0) {
        .px => |px| px,
        else => 0,
    };
}

fn complexMargin(style: cascade.Style) bool {
    for ([_]?cascade.MarginLength{ style.margin_top, style.margin_right, style.margin_bottom, style.margin_left }) |value| {
        if (value) |length| if (length != .px) return true;
    }
    return false;
}

fn onlyFlexInlineAuto(style: cascade.Style) bool {
    for ([_]?cascade.MarginLength{ style.margin_top, style.margin_bottom }) |maybe| {
        if (maybe) |value| if (value != .px) return false;
    }
    for ([_]?cascade.MarginLength{ style.margin_left, style.margin_right }) |maybe| {
        if (maybe) |value| if (value != .px and value != .auto) return false;
    }
    return true;
}

fn onlyFlexBlockAuto(style: cascade.Style) bool {
    for ([_]?cascade.MarginLength{ style.margin_left, style.margin_right }) |maybe| {
        if (maybe) |value| if (value != .px) return false;
    }
    for ([_]?cascade.MarginLength{ style.margin_top, style.margin_bottom }) |maybe| {
        if (maybe) |value| if (value != .px and value != .auto) return false;
    }
    return true;
}

fn resolveMargin(value: ?cascade.MarginLength, fallback: i32, containing_width: ?u32) !i32 {
    return switch (value orelse return fallback) {
        .auto => 0,
        .px => |px| px,
        .px64 => error.UnsupportedFractionalMargin,
        .cqw => error.UnprovenContainerFrame,
        .percent => |percent| blk: {
            if (percent == 0) break :blk 0;
            const width = containing_width orelse return error.UnsupportedMarginContainingBlock;
            const scaled = @as(i64, percent) * width;
            if (@mod(scaled, 100) != 0) return error.UnsupportedFractionalMargin;
            const used = @divExact(scaled, 100);
            if (@abs(used) > layout.max_viewport_axis) return error.UnsupportedMarginValue;
            break :blk @intCast(used);
        },
    };
}

fn normalBlockTag(tag: []const u8) bool {
    return isAny(tag, &.{ "div", "section", "article", "main", "header", "footer", "aside", "nav" });
}

fn ordinaryClearanceMarginLeaf(plan: Plan) bool {
    return !plan.generated and !plan.anonymous_body and plan.navigation_href == null and plan.first_letter == null and
        !plan.flex_item and plan.flex_row == null and plan.grid_template == null and plan.columns == null and
        !hasTranslation(plan.style) and (plan.style.opacity orelse 1) == 1 and
        !plan.style.hasCornerPaint() and plan.positioned_parent == null;
}

/// Materialize previously boxless structural ancestors only when a
/// descendant has a real computed clear declaration. Each ancestor owns
/// exactly one authored block child and no text run; earlier paint/order
/// cannot be retroactively changed.
fn materializeClearAncestors(plans: *[layout.max_blocks]Plan, count: *usize, doc: dom.Document, at: usize, body_index: ?usize, states: []State) !?usize {
    var candidates: [cascade.max_ancestors]usize = undefined;
    var length: usize = 0;
    var child = at;
    while (!isDirectBodyChild(doc, child, body_index)) {
        const parent = doc.nodes[child].parent orelse return null;
        const parent_state = states[parent];
        const style = parent_state.computed.style;
        if (!normalBlockTag(doc.nodes[parent].value) or parent_state.hidden or parent_state.owner != null or hasBoxStyle(style) or
            style.display != null or style.position != null or style.white_space == .pre or style.white_space == .pre_wrap or
            (style.opacity orelse 1) != 1 or (style.overflow_x orelse .visible) != .visible or
            (style.overflow_y orelse .visible) != .visible or (style.float orelse .none) != .none or
            (style.clear orelse .none) != .none or length == candidates.len)
            return null;
        for (doc.nodes[parent + 1 ..], parent + 1..) |candidate, j| {
            if (!isDescendant(doc, j, parent)) break;
            if (candidate.parent != parent) continue;
            if (j != child and (candidate.kind == .element or dom.trim(candidate.value).len != 0)) return null;
        }
        candidates[length] = parent;
        length += 1;
        child = parent;
    }
    var owner: ?usize = null;
    while (length > 0) {
        length -= 1;
        const node = candidates[length];
        const next_owner = try addPlan(plans, count, node, states[node], false, states[node].computed.style);
        plans[next_owner].flow_parent = owner;
        states[node].owner = next_owner;
        owner = next_owner;
    }
    return owner;
}

fn hasOnlyInlineChildren(doc: dom.Document, i: usize) bool {
    var j = i + 1;
    while (j < doc.nodes.len and isDescendant(doc, j, i)) : (j += 1) {
        const node = doc.nodes[j];
        if (node.kind == .element and !isAny(node.value, &.{ "span", "b", "strong", "br" })) return false;
    }
    return true;
}

/// Preserve a transparent block wrapper if its direct contents form
/// ordinary block flow. Do not manufacture an owner across an anonymous
/// inline line or across a descendant's own containing block.
fn hasOrdinaryBlockChildren(doc: dom.Document, i: usize) bool {
    var found = false;
    var j = i + 1;
    while (j < doc.nodes.len and isDescendant(doc, j, i)) : (j += 1) {
        const child = doc.nodes[j];
        if (@as(usize, child.parent orelse continue) != i) continue;
        if (child.kind == .text) {
            for (child.value) |ch| if (!whitespace(ch)) return false;
        } else if (normalBlockTag(child.value) or dom.eq(child.value, "p")) {
            found = true;
        } else {
            return false;
        }
    }
    return found;
}

fn isDirectBodyChild(doc: dom.Document, i: usize, body_index: ?usize) bool {
    const parent = doc.nodes[i].parent;
    return if (body_index) |body| parent != null and parent.? == body else parent == null;
}

fn paragraphDefaults(style: *cascade.Style, computed: cascade.Computed) !void {
    if (style.margin_top != null and style.margin_bottom != null) return;
    if ((style.margin_top == null and computed.margin_top_authored) or
        (style.margin_bottom == null and computed.margin_bottom_authored))
        return error.UnsupportedBodyMarginCollapse;
    if (computed.font_px < 0 or computed.font_px > layout.max_viewport_axis or @trunc(computed.font_px) != computed.font_px)
        return error.UnsupportedBodyMarginCollapse;
    const one_em: i32 = @intFromFloat(computed.font_px);
    if (style.margin_top == null) style.margin_top = .{ .px = one_em };
    if (style.margin_bottom == null) style.margin_bottom = .{ .px = one_em };
}

fn horizontalRuleDefaults(style: *cascade.Style, font_px: f64) !void {
    const borders = style.borders orelse return error.UnsupportedHorizontalRuleBorder;
    if (borders.style_explicit_mask != 0b1111) return error.UnsupportedHorizontalRuleBorder;
    if (style.margin_left == null) style.margin_left = .auto;
    if (style.margin_right == null) style.margin_right = .auto;
    if (style.margin_top == null or style.margin_bottom == null) {
        const default_block_margin = font_px / 2;
        if (default_block_margin > layout.max_metric or @trunc(default_block_margin) != default_block_margin)
            return error.UnsupportedHorizontalRuleMargin;
        const margin: i32 = @intFromFloat(default_block_margin);
        if (style.margin_top == null) style.margin_top = .{ .px = margin };
        if (style.margin_bottom == null) style.margin_bottom = .{ .px = margin };
    }
}

fn isAutoPositionInset(offset: ?cascade.Offset) bool {
    return offset == null or offset.? == .auto;
}

// A relative title with a zero current displacement does not
// change the per-line drawing origin; keep transformed and stacked cases out.
fn capturedWrapDefiniteWidth(style: cascade.Style) bool {
    const width = style.width orelse return false;
    return switch (width) {
        .px => |px| px > 0,
        // In this route the actual owning body has an independently
        // certified integral content width. Do not round percentages
        // into a different width or reuse this for an intrinsic basis.
        .percent => |percent| percent == 100,
        else => false,
    };
}

fn unshiftedRelativeCapturedText(style: cascade.Style) bool {
    if (style.position != .relative or hasTranslation(style) or
        (style.z_index != null and style.z_index.? != .auto) or (style.opacity orelse 1) != 1 or
        style.isolation == .isolate)
        return false;
    for ([_]?cascade.Offset{ style.left, style.right, style.top, style.bottom }) |inset| {
        if (inset) |offset| {
            if (offset != .auto and (offset != .px or offset.px != 0)) return false;
        }
    }
    return true;
}

fn hasTranslation(style: cascade.Style) bool {
    return (if (style.transform) |t| t.enabled else false) or (if (style.translate) |t| t.enabled else false);
}

fn preferredAspectRatio(style: cascade.Style) ?layout.AspectRatio {
    return switch (style.aspect_ratio orelse .auto) {
        .auto => null,
        .ratio => |ratio| .{ .wide = ratio.wide, .tall = ratio.tall, .content_basis = ratio.content_basis },
    };
}

fn mapColumns(style: cascade.Style, font_px: f64) !layout.multicol.Columns {
    const gap = switch (style.column_gap orelse .normal) {
        .px => |px| px,
        .normal => gap: {
            const integral = @round(font_px);
            if (@abs(integral - font_px) > 1e-9) return error.UnsupportedColumnGeometry;
            break :gap @as(u32, @intFromFloat(integral));
        },
    };
    return .{
        .count = switch (style.column_count orelse .auto) {
            .auto => null,
            .integer => |n| n,
        },
        .width = switch (style.column_width orelse .auto) {
            .auto => null,
            .px => |n| n,
        },
        .gap = gap,
        .fill = switch (style.column_fill orelse .balance) {
            .auto => .auto,
            .balance => .balance,
            .balance_all => return error.UnsupportedMulticolScope,
        },
        .orphans = if (style.orphans) |value| value.count else 2,
        .widows = if (style.widows) |value| value.count else 2,
    };
}

fn mapOutline(style: cascade.Style, text_color: ?cascade.Color) !?OutlinePaint {
    const stroke = style.outline_style orelse .none;
    if (stroke == .none) return null;
    const width = (style.outline_width orelse cascade.Outline.Length.medium).source.magnitude;
    if (width == 0) return null;
    const offset = (style.outline_offset orelse cascade.Outline.Length.zero).source.magnitude;
    const ink = switch (style.outline_color orelse cascade.ColumnRuleColor{ .color = .current_color }) {
        .color => |value| switch (value) {
            .current_color => text_color orelse cascade.systemRgb(.canvas_text, style.color_scheme orelse .light),
            .transparent => return null,
            .rgb => |rgb| rgb,
        },
        .system => |name| cascade.systemRgb(name, style.color_scheme orelse .light),
    };
    if (ink.a == 0) return null;
    // Subpixel placement needs a separately verified paint snapping path.
    if (@trunc(offset) != offset or ink.a != 255) return error.UnsupportedOutlinePaint;
    if (stroke != .solid and stroke != .double) return error.UnsupportedOutlinePaint;
    return .{
        .width = @intFromFloat(@max(1, @floor(width))),
        .offset = @intFromFloat(offset),
        .color = ink,
        .stroke = stroke,
    };
}

fn mapColumnRule(style: cascade.Style, text_color: ?cascade.Color) !?ColumnRule {
    switch (style.column_rule_style orelse .none) {
        .none, .hidden => return null,
        .solid => {},
        else => return error.UnsupportedColumnRuleStyle,
    }
    const width = style.column_rule_width orelse 3;
    if (width == 0) return null;
    const color = switch (style.column_rule_color orelse cascade.ColumnRuleColor{ .color = .current_color }) {
        .color => |v| switch (v) {
            .current_color => text_color orelse cascade.systemRgb(.canvas_text, .light),
            .transparent => return null,
            .rgb => |rgb| rgb,
        },
        .system => |system| cascade.systemRgb(system, style.color_scheme orelse .light),
    };
    return .{ .width = width, .color = color };
}

fn mapColumnBreak(value: ?cascade.Columns.Break) layout.multicol.Break {
    return switch (value orelse .auto) {
        .auto => .auto,
        .column => .column,
        .avoid_column, .avoid => .avoid_column,
    };
}

fn hiddenVisibility(style: cascade.Style) bool {
    return switch (style.visibility orelse .visible) {
        .visible => false,
        .hidden, .collapse => true,
    };
}

fn hasBackgroundImage(style: cascade.Style) bool {
    return if (style.background_image) |image| cascade.StaticBackground.paints(image) else false;
}

fn hasBoxStyle(style: cascade.Style) bool {
    // box-sizing alone cannot create an independently painted or sized
    // leaf. Its selection is retained and used when dimensions are present.
    return clipTag(style.clip_path) == .empty_border_box or (style.float orelse .none) != .none or (style.clear orelse .none) != .none or style.hasColumns() or (style.column_span orelse .none) == .all or preferredAspectRatio(style) != null or style.hasCornerPaint() or hasTranslation(style) or (style.position != null and style.position != .static) or style.width != null or style.min_width != null or style.max_width != null or stretchFor(style).blockAxis() or heightBound(style.height) != null or heightBound(style.min_height) != null or heightBound(style.max_height) != null or
        style.padding_top != null or style.padding_right != null or style.padding_bottom != null or style.padding_left != null or
        style.margin_top != null or style.margin_right != null or style.margin_bottom != null or style.margin_left != null or
        style.background_color != null or hasBackgroundImage(style) or (style.box_shadow != null and style.box_shadow.? != .none) or
        (style.outline_style != null and style.outline_style != .none) or hasPhysicalBorder(style) or
        (style.borders == null and (style.border_color != null or style.border_width != null));
}

fn stretchFor(style: cascade.Style) layout.StretchSizing {
    return .{
        .width = style.width != null and style.width.? == .stretch,
        .min_width = style.min_width != null and style.min_width.? == .stretch,
        .max_width = style.max_width != null and style.max_width.? == .stretch,
        .height = style.height != null and style.height.? == .stretch,
        .min_height = style.min_height != null and style.min_height.? == .stretch,
        .max_height = style.max_height != null and style.max_height.? == .stretch,
    };
}

fn heightBound(height: ?cascade.Height) ?layout.Width {
    return switch (height orelse return null) {
        .px => |n| .{ .px = n },
        .percent => |n| .{ .percent = n },
        .auto, .none, .fractional_px, .stretch, .container_length => null,
    };
}

/// Retain the continuous preferred height through cascade. A whole-pixel
/// used-size trajectory is exact when an absolute bound dominates it.
/// This is lexically earlier than pixel layout but semantically a used-box
/// clamp: all three properties share the same border/content box basis.
fn positionForHeightProjection(style: cascade.Style) bool {
    return (style.position orelse .static) != .static or
        (style.display != null and style.display != .block) or
        preferredAspectRatio(style) != null or style.hasColumns() or
        (style.float orelse .none) != .none or (style.clear orelse .none) != .none or hasTranslation(style);
}

fn projectBlockHeight(tentative: f64, min_height: ?cascade.Height, max_height: ?cascade.Height) !u32 {
    const minimum: u32 = if (min_height) |min| switch (min) {
        .px => |px| px,
        .auto => 0,
        else => return error.UnsupportedFractionalGeometry,
    } else 0;
    const maximum: ?u32 = if (max_height) |max| switch (max) {
        .px => |px| px,
        .none => null,
        else => return error.UnsupportedFractionalGeometry,
    } else null;
    if (maximum) |high| {
        if (tentative >= @as(f64, @floatFromInt(high))) return @max(minimum, high);
    }
    if (tentative <= @as(f64, @floatFromInt(minimum))) return minimum;
    return error.UnsupportedFractionalGeometry;
}

fn sizeContainer(style: cascade.Style) bool {
    return style.container_type == .size or style.container_type == .inline_size;
}

fn unresolvedContainerHeight(style: cascade.Style) bool {
    return style.height != null and style.height.? == .container_length;
}

/// Same definite box and absolute bounds used by ordinary block layout.
/// The inline witness has already excluded percent padding and dependent
/// horizontal inputs. Never use available height or children as the basis.
fn measureDefiniteContainerBlock(block: layout.Block) !stages.BlockMeasurement {
    const preferred = block.content_height orelse return error.UnprovenContainerFrame;
    if (block.percent_padding.any() or block.relative_height != null or
        (block.min_height != null and block.min_height.? != .px) or
        (block.max_height != null and block.max_height.? != .px))
        return error.UnprovenContainerFrame;
    const border = block.border_edges orelse layout.Insets{
        .top = block.border_width,
        .right = block.border_width,
        .bottom = block.border_width,
        .left = block.border_width,
    };
    const padding = block.padding orelse layout.Insets{};
    const inset = padding.top + padding.bottom + border.top + border.bottom;
    const bounds = try layout.HeightBounds.resolve(block.min_height, block.max_height, null, block.box_sizing, inset);
    const content = bounds.definite(try layout.resolveHeightBound(.{ .px = preferred }, null, block.box_sizing, inset)).?;
    return .{ .content_px = content, .border_box_px = content + inset };
}

fn fixedHeight(height: ?cascade.Height) ?u32 {
    return switch (height orelse return null) {
        .px => |n| n,
        else => null,
    };
}

fn percentHeight(height: ?cascade.Height) ?u32 {
    return switch (height orelse return null) {
        .percent => |n| n,
        else => null,
    };
}

fn requiresHeightFlow(style: cascade.Style) bool {
    return stretchFor(style).blockAxis() or percentHeight(style.height) != null or heightBound(style.min_height) != null or heightBound(style.max_height) != null;
}

fn fractionalWidth(w: ?cascade.Width) ?layout.FractionalWidth {
    return if (w) |value| switch (value) {
        .fractional_px => |d| .{ .significand = d.significand, .scale = d.scale, .unit = .px },
        .fractional_percent => |d| .{ .significand = d.significand, .scale = d.scale, .unit = .percent },
        else => null,
    } else null;
}

fn widthBound(width: ?cascade.Width) !?layout.Width {
    return switch (width orelse return null) {
        .px => |n| .{ .px = n },
        .percent => |n| .{ .percent = n },
        .min_content, .max_content, .fit_content => error.UnsupportedIntrinsicInlineSize,
        .fractional_px, .fractional_percent => error.UnsupportedFractionalWidthScope,
        .stretch => null,
    };
}

fn paddingPixels(length: ?cascade.PaddingLength) ?u32 {
    return switch (length orelse return null) {
        .px => |value| value,
        .percent => null,
    };
}

fn paddingPercent(length: ?cascade.PaddingLength) ?f64 {
    return switch (length orelse return null) {
        .percent => |value| value,
        .px => null,
    };
}

fn percentagePaddingFor(style: cascade.Style) layout.PercentPadding {
    return .{
        .top = paddingPercent(style.padding_top),
        .right = paddingPercent(style.padding_right),
        .bottom = paddingPercent(style.padding_bottom),
        .left = paddingPercent(style.padding_left),
    };
}

fn paddingFor(style: cascade.Style, default_padding: u32) ?layout.Insets {
    if (style.padding_top == null and style.padding_right == null and style.padding_bottom == null and style.padding_left == null) return null;
    // The compositor default is per side. A longhand only replaces its
    // own side; an authored zero must still override the default.
    return .{
        .top = paddingPixels(style.padding_top) orelse default_padding,
        .right = paddingPixels(style.padding_right) orelse default_padding,
        .bottom = paddingPixels(style.padding_bottom) orelse default_padding,
        .left = paddingPixels(style.padding_left) orelse default_padding,
    };
}

fn emitByte(bytes: []u8, span: *Span, ch: u8) !void {
    if (span.len == bytes.len) return error.InputLimit;
    bytes[span.len] = ch;
    span.len += 1;
}

fn normalize(bytes: []u8, span: *Span, raw: []const u8, mode: layout.WhiteSpace, decoded: bool, resolver: ?CharacterReferenceResolver) !void {
    const preserve = mode == .pre or mode == .pre_wrap or mode == .break_spaces;
    var i: usize = 0;
    while (i < raw.len) {
        var ch = raw[i];
        if (ch == '&' and !decoded) {
            if (resolver) |resolve| {
                var utf8: [8]u8 = undefined;
                if (resolve(raw[i..], false, &utf8)) |ref| {
                    for (utf8[0..ref.utf8_len]) |byte| try emitNormalizedByte(bytes, span, byte, mode, preserve);
                    i += ref.consumed;
                    continue;
                }
                i += 1;
            } else if (try asciiEntity(raw[i..])) |entity| {
                ch = entity.byte;
                i += entity.consumed;
            } else i += 1;
        } else if (ch == '\r') {
            i += if (i + 1 < raw.len and raw[i + 1] == '\n') @as(usize, 2) else 1;
            ch = '\n';
        } else i += 1;
        try emitNormalizedByte(bytes, span, ch, mode, preserve);
    }
}

fn emitNormalizedByte(bytes: []u8, span: *Span, ch: u8, mode: layout.WhiteSpace, preserve: bool) !void {
    if (preserve) {
        if (ch == '\t') return error.UnsupportedPreservedTab;
        try emitByte(bytes, span, if (ch == '\r' or ch == '\x0c') '\n' else ch);
        return;
    }
    if (mode == .pre_line and ch == '\n') {
        span.pending = false;
        try emitByte(bytes, span, ch);
        return;
    }
    if (whitespace(ch)) {
        if (span.len != 0 and bytes[span.len - 1] != '\n') span.pending = true;
        return;
    }
    if (span.pending) {
        try emitByte(bytes, span, ' ');
        span.pending = false;
    }
    try emitByte(bytes, span, ch);
}

fn englishDefaultLatin(language: []const u8) bool {
    return dom.eq(language, "en") or dom.eq(language, "en-US");
}

fn languageAttribute(element: cascade.Element, xhtml: bool) ?[]const u8 {
    var html: ?[]const u8 = null;
    for (element.attributes) |attr| {
        if (xhtml and dom.eq(attr.name, "xml:lang")) return attr.value;
        if (dom.eq(attr.name, "lang")) html = attr.value;
    }
    return html;
}

fn turkicLanguage(lang: []const u8) bool {
    const primary = lang[0 .. std.mem.indexOfScalar(u8, lang, '-') orelse lang.len];
    return isAny(primary, &.{ "tr", "az" });
}

/// Mutate only the owned, normalized visual run. Byte positions, whitespace
/// fragments, DOM source and ownership remain unchanged. Layout and paint
/// consume these same mapped glyphs. Multi-byte and locale-specific casing
/// are not approximated by the admitted ASCII typography path.
/// The conservative English subset covers alphabetic runs separated by
/// CSS whitespace. The prior normalized byte carries word context across
/// eligible inline fragments. Unknown punctuation, digits, Unicode, and
/// locale-specific title casing cannot be safely changed by this lane.
fn capitalizeAscii(bytes: []u8, previous: ?u8, english: bool) !void {
    if (bytes.len == 0) return;
    if (!english) return error.UnsupportedUnicodeTextTransform;
    if (previous) |ch| {
        if (!whitespace(ch) and !std.ascii.isAlphabetic(ch)) return error.UnsupportedUnicodeTextTransform;
    }
    for (bytes) |ch| {
        if (!whitespace(ch) and !std.ascii.isAlphabetic(ch)) return error.UnsupportedUnicodeTextTransform;
    }
    var at_start = if (previous) |ch| whitespace(ch) else true;
    for (bytes) |*ch| {
        if (whitespace(ch.*)) {
            at_start = true;
        } else {
            if (at_start) ch.* = std.ascii.toUpper(ch.*);
            at_start = false;
        }
    }
}

fn mapVisualText(bytes: []u8, transform: cascade.TextTransform, turkic: bool, previous: ?u8, english: bool) !void {
    if (transform == .capitalize) return capitalizeAscii(bytes, previous, english);
    if (transform == .none) return;
    for (bytes) |ch| {
        if (ch > 0x7f or (turkic and ((transform == .uppercase and ch == 'i') or
            (transform == .lowercase and ch == 'I'))))
            return error.UnsupportedUnicodeTextTransform;
    }
    for (bytes) |*ch| ch.* = switch (transform) {
        .none, .capitalize => unreachable,
        .uppercase => std.ascii.toUpper(ch.*),
        .lowercase => std.ascii.toLower(ch.*),
    };
}

fn asciiEntity(source: []const u8) !?struct { byte: u8, consumed: usize } {
    if (source.len < 2 or !(std.ascii.isAlphabetic(source[1]) or source[1] == '#')) return null;
    var end: usize = 2;
    while (end < source.len and std.ascii.isAlphanumeric(source[end])) : (end += 1) {}
    if (end == source.len or source[end] != ';') return error.UnsupportedTextEntity;
    const token = source[1..end];
    const byte: u8 = if (token[0] == '#') blk: {
        const hex = token.len > 1 and (token[1] == 'x' or token[1] == 'X');
        const digits = token[(if (hex) @as(usize, 2) else 1)..];
        if (digits.len == 0) return error.UnsupportedTextEntity;
        const value = std.fmt.parseInt(u8, digits, if (hex) 16 else 10) catch return error.UnsupportedTextEntity;
        if (!whitespace(value) and (value < 0x20 or value >= 0x7f)) return error.UnsupportedTextEntity;
        break :blk value;
    } else found: {
        for ([_]struct { []const u8, u8 }{ .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "apos", '\'' }, .{ "quot", '"' } }) |entry| {
            if (std.mem.eql(u8, token, entry[0])) break :found entry[1];
        }
        return error.UnsupportedTextEntity;
    };
    return .{ .byte = byte, .consumed = end + 1 };
}

fn styleTag(source: []const u8, doc: dom.Document, parsed: ?[]const NodeInfo, index: usize, decoded: ?*AttributeBuffer) !Opening {
    if (parsed) |nodes| return .{ .attrs = nodes[index].attrs, .after = 0 };
    if (decoded) |sink| {
        sink.used = 0;
        sink.decoded_used = 0;
    }
    return opening(source, doc.nodes[index].value, decoded);
}

const author_layers = @import("layer_plan.zig");
const css_spaces = " \t\r\n\x0c";

fn scrollKeyword(raw: []const u8) bool {
    return isAny(raw, &.{ "auto", "smooth", "initial", "inherit", "unset", "revert", "revert-layer" });
}

fn fixedScrollKeyPresent(source: []const u8) bool {
    return std.ascii.findIgnoreCase(source, "scroll-behavior") != null;
}

fn fixedScrollDeclarationValue(key: []const u8, value: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(key, "scroll-behavior")) return scrollKeyword(value);
    if (isAny(value, &.{ "initial", "inherit", "unset", "revert", "revert-layer" })) return true;
    var items = std.mem.tokenizeAny(u8, value, css_spaces);
    const first = items.next() orelse return false;
    if (!isAny(first, &.{ "auto", "contain", "none" })) return false;
    const second = items.next() orelse return true;
    return std.ascii.eqlIgnoreCase(key, "overscroll-behavior") and
        isAny(second, &.{ "auto", "contain", "none" }) and items.next() == null;
}

/// Scroll-boundary default actions and scroll animations cannot run
/// in a certified, fixed-offset first snapshot. This is only a paint
/// projection, not support for interactive chaining or scroll APIs.
/// Preserve every non-target byte and all offsets. Only top-level literal
/// declarations validated by the shared cascade scanner can be blanked.
fn projectFixedScrollBody(body: []u8) !usize {
    if (!fixedScrollKeyPresent(body)) return 0;
    var rest = body;
    var projected: usize = 0;
    while (rest.len != 0) {
        const end = try cascade.declarationEnd(rest);
        const raw = rest[0..end];
        rest = if (end < rest.len) rest[end + 1 ..] else rest[rest.len..];
        const colon = std.mem.indexOfScalar(u8, raw, ':') orelse continue;
        const key = std.mem.trim(u8, raw[0..colon], css_spaces);
        if (!isAny(key, &.{ "scroll-behavior", "overscroll-behavior", "overscroll-behavior-x", "overscroll-behavior-y", "overscroll-behavior-inline", "overscroll-behavior-block" })) continue;
        var value = std.mem.trim(u8, raw[colon + 1 ..], css_spaces);
        if (try cascade.declarationImportantAt(value)) |bang| {
            if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, value[bang + 1 ..], css_spaces), "important"))
                return error.UnsupportedScrollBehaviorValue;
            value = std.mem.trim(u8, value[0..bang], css_spaces);
        }
        if (!fixedScrollDeclarationValue(key, value)) return error.UnsupportedScrollBehaviorValue;
        @memset(raw, ' ');
        projected += 1;
    }
    return projected;
}

fn projectFixedScrollSheet(sheet: []u8) !usize {
    if (!fixedScrollKeyPresent(sheet)) return 0;
    var rest = sheet;
    var projected: usize = 0;
    while (true) {
        rest = rest[rest.len - std.mem.trimStart(u8, rest, css_spaces).len ..];
        if (rest.len == 0) return projected;
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.InvalidSyntax;
            rest = rest[end + 2 ..];
            continue;
        }
        const rule = try cascade.findRule(rest);
        projected += try projectFixedScrollBody(rest[rule.open + 1 .. rule.close]);
        rest = rest[rule.close + 1 ..];
    }
}

fn certifyStaticCursorBody(body: []const u8) !usize {
    if (std.ascii.findIgnoreCase(body, "cursor") == null) return 0;
    var rest = body;
    var projected: usize = 0;
    while (rest.len != 0) {
        const end = try cascade.declarationEnd(rest);
        const raw = rest[0..end];
        rest = if (end < rest.len) rest[end + 1 ..] else rest[rest.len..];
        const colon = std.mem.indexOfScalar(u8, raw, ':') orelse continue;
        const key = std.mem.trim(u8, raw[0..colon], css_spaces);
        if (!std.ascii.eqlIgnoreCase(key, "cursor")) continue;
        var value = std.mem.trim(u8, raw[colon + 1 ..], css_spaces);
        if (try cascade.declarationImportantAt(value)) |bang| {
            if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, value[bang + 1 ..], css_spaces), "important"))
                return error.UnsupportedStaticCursorValue;
            value = std.mem.trim(u8, value[0..bang], css_spaces);
        }
        // Keep the declarations for the actual cascade. The fixed host
        // only certifies that a bounded keyword (or rejected CSS syntax)
        // cannot require drawing the platform pointer into the page.
        switch (cascade.CursorValue.parse(value) catch return error.UnsupportedStaticCursorValue) {
            .invalid => continue,
            else => {},
        }
        projected += 1;
    }
    return projected;
}

fn certifyStaticCursorSheet(sheet: []const u8) !usize {
    if (std.ascii.findIgnoreCase(sheet, "cursor") == null) return 0;
    var rest = sheet;
    var count: usize = 0;
    while (true) {
        rest = rest[rest.len - std.mem.trimStart(u8, rest, css_spaces).len ..];
        if (rest.len == 0) return count;
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.InvalidSyntax;
            rest = rest[end + 2 ..];
            continue;
        }
        const rule = try cascade.findRule(rest);
        count += try certifyStaticCursorBody(rest[rule.open + 1 .. rule.close]);
        rest = rest[rule.close + 1 ..];
    }
}

const StockInitialProjection = struct {
    touch_scroll: usize = 0,
    gecko_appearance: usize = 0,
    ms_interpolation: usize = 0,
    osx_smoothing: usize = 0,
    moz_box_sizing: usize = 0,
    unregistered_tab_size: usize = 0,
    linux_webkit_smoothing: usize = 0,
    transitions: usize = 0,
    user_selection: usize = 0,
};

fn initialTransitionSyntax(value: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(value, "none")) return true;
    const seconds = cascade.transitionSeconds;
    var entries = std.mem.splitScalar(u8, value, ',');
    var count: usize = 0;
    while (entries.next()) |entry| {
        count += 1;
        if (count > 8) return false;
        var tokens = std.mem.tokenizeAny(u8, entry, css_spaces);
        const property = tokens.next() orelse return false;
        if (!isAny(property, &.{ "border-color", "box-shadow", "background-color", "color", "opacity", "transform", "visibility" })) return false;
        if (!seconds(tokens.next() orelse return false)) return false;
        const ease = tokens.next() orelse return false;
        if (!isAny(ease, &.{ "linear", "ease", "ease-in", "ease-out", "ease-in-out" })) return false;
        if (tokens.next() != null) return false;
    }
    return count != 0;
}

/// Only the declaration grammar is reused: a fresh, scripts-off frame has
/// no previous author style or transition timeline. All eligible
/// subproperties and the shorthand belong to that same metadata-only set.
/// Starting-style rules must remain rejected or independently proven absent
/// by media.flatten before any declaration reaches this projection.
fn typedInitialTransition(key: []const u8, raw: []const u8) bool {
    const webkit = std.ascii.startsWithIgnoreCase(key, "-webkit-");
    const name = if (webkit) key["-webkit-".len..] else key;
    const canonical = for ([_][]const u8{
        "transition", "transition-property", "transition-duration", "transition-timing-function", "transition-delay", "transition-behavior",
    }) |known| {
        if (std.ascii.eqlIgnoreCase(name, known)) break known;
    } else return false;
    if (webkit and std.mem.eql(u8, canonical, "transition-behavior")) return false;
    if (std.ascii.findIgnoreCase(raw, "var(") != null or std.ascii.findIgnoreCase(raw, "env(") != null) return false;
    const bang = cascade.declarationImportantAt(raw) catch return false;
    const value = if (bang) |at| v: {
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, raw[at + 1 ..], css_spaces), "important")) return false;
        break :v std.mem.trim(u8, raw[0..at], css_spaces);
    } else raw;
    return cascade.specifiedValue(canonical, value) == .valid;
}

/// Project properties verified inert or unregistered on this fresh,
/// scripts-off, fixed desktop profile. @starting-style and animations are
/// not admitted by the upstream CSS scanner, so they never acquire an
/// initial state or a timeline here. Other properties and bytes survive.
fn ignoredStockPosition(value: []const u8) !bool {
    if (std.ascii.findIgnoreCase(value, "-webkit-sticky") == null) return false;
    const plain = if (try cascade.declarationImportantAt(value)) |bang| resolve: {
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, value[bang + 1 ..], css_spaces), "important")) break :resolve value;
        break :resolve std.mem.trim(u8, value[0..bang], css_spaces);
    } else value;
    return std.ascii.eqlIgnoreCase(plain, "-webkit-sticky");
}

// Chromium's verified stock Linux CSSOM has no property by this
// spelling. Only the observed, known structured value at this fixed
// layer may disappear; this does not affect the portable parser.
fn projectStockTouchCalloutBody(body: []u8) !usize {
    var removed: usize = 0;
    if (std.ascii.findIgnoreCase(body, "-webkit-touch-callout") == null) return removed;
    var rest = body;
    while (rest.len != 0) {
        const end = try cascade.declarationEnd(rest);
        const raw = rest[0..end];
        rest = if (end < rest.len) rest[end + 1 ..] else rest[rest.len..];
        const colon = std.mem.indexOfScalar(u8, raw, ':') orelse continue;
        const key = std.mem.trim(u8, raw[0..colon], css_spaces);
        const value = std.mem.trim(u8, raw[colon + 1 ..], css_spaces);
        if (!std.ascii.eqlIgnoreCase(key, "-webkit-touch-callout") or !std.ascii.eqlIgnoreCase(value, "none")) continue;
        @memset(raw, ' ');
        removed += 1;
    }
    return removed;
}

// A linked paired snapshot prepares each candidate from the immutable
// source without before-change style or a clock. Author transitions can
// therefore only be inert metadata here. Starting-style and animations
// remain in the upstream flatten/compiler guards.
const stock_css_compat = @import("stock_css_compat.zig");
const QuietMetadata = struct {
    transitions: usize = 0,
    invalid_legacy_position: usize = 0,
    unregistered_scroll_physics: usize = 0,
    unregistered_gecko_appearance: usize = 0,
    unregistered_gecko_selection: usize = 0,
    known_selection_declarations: usize = 0,
};

fn projectQuietPaintMetadataBody(body: []u8, selection_paint_absent: bool) !QuietMetadata {
    var removed: QuietMetadata = .{};
    var rest = body;
    while (rest.len != 0) {
        const end = try cascade.declarationEnd(rest);
        const raw = rest[0..end];
        rest = if (end < rest.len) rest[end + 1 ..] else rest[rest.len..];
        const colon = std.mem.indexOfScalar(u8, raw, ':') orelse continue;
        const key = std.mem.trim(u8, raw[0..colon], css_spaces);
        const value = std.mem.trim(u8, raw[colon + 1 ..], css_spaces);
        if (typedInitialTransition(key, value)) {
            @memset(raw, ' ');
            removed.transitions += 1;
        } else if (std.ascii.eqlIgnoreCase(key, "position") and try ignoredStockPosition(value)) {
            // Pinned Chromium rejects this exact legacy token before
            // cascade. Preserve every authored valid fallback/inset.
            @memset(raw, ' ');
            removed.invalid_legacy_position += 1;
        } else if (stock_css_compat.classify(key, value)) |kind| {
            // This is only the exact unregistered stock declaration. Real
            // overflow and the Chromium appearance alias retain their cascade.
            @memset(raw, ' ');
            switch (kind) {
                .legacy_scroll_physics => removed.unregistered_scroll_physics += 1,
                .legacy_gecko_appearance => removed.unregistered_gecko_appearance += 1,
                .legacy_gecko_selection => removed.unregistered_gecko_selection += 1,
            }
        } else if (selection_paint_absent and selectionNone(key, value)) {
            // These are real Chromium properties. This projection grants
            // no selection semantics to a resumed frame or a script.
            @memset(raw, ' ');
            removed.known_selection_declarations += 1;
        }
    }
    return removed;
}

fn selectionNone(key: []const u8, value: []const u8) bool {
    return (std.ascii.eqlIgnoreCase(key, "user-select") or
        std.ascii.eqlIgnoreCase(key, "-webkit-user-select")) and std.ascii.eqlIgnoreCase(value, "none");
}

fn projectQuietPaintMetadataSheet(sheet: []u8) !QuietMetadata {
    return projectQuietPaintMetadataSheetWithSelection(sheet, false);
}

fn projectQuietPaintMetadataSheetWithSelection(sheet: []u8, selection_paint_absent: bool) !QuietMetadata {
    var skipped: QuietMetadata = .{};
    var rest = sheet;
    while (true) {
        rest = rest[rest.len - std.mem.trimStart(u8, rest, css_spaces).len ..];
        if (rest.len == 0) return skipped;
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.InvalidSyntax;
            rest = rest[end + 2 ..];
            continue;
        }
        const hit = try cascade.findRule(rest);
        const got = try projectQuietPaintMetadataBody(rest[hit.open + 1 .. hit.close], selection_paint_absent);
        skipped.transitions += got.transitions;
        skipped.invalid_legacy_position += got.invalid_legacy_position;
        skipped.unregistered_scroll_physics += got.unregistered_scroll_physics;
        skipped.unregistered_gecko_appearance += got.unregistered_gecko_appearance;
        skipped.unregistered_gecko_selection += got.unregistered_gecko_selection;
        skipped.known_selection_declarations += got.known_selection_declarations;
        rest = rest[hit.close + 1 ..];
    }
}

fn projectStockInitialSheet(sheet: []u8, fixed_capture: bool) !StockInitialProjection {
    return projectStockInitialSheetFor(sheet, fixed_capture, false);
}

fn projectStockInitialSheetFor(sheet: []u8, fixed_capture: bool, retain_transitions: bool) !StockInitialProjection {
    if (!stock_css_compat.mayContain(sheet, .legacy_scroll_physics) and
        !stock_css_compat.mayContain(sheet, .legacy_gecko_appearance) and
        std.ascii.findIgnoreCase(sheet, "transition") == null and std.ascii.findIgnoreCase(sheet, "user-select") == null and
        std.ascii.findIgnoreCase(sheet, "-webkit-sticky") == null and
        (!fixed_capture or (std.ascii.findIgnoreCase(sheet, "-ms-interpolation-mode") == null and
            std.ascii.findIgnoreCase(sheet, "-moz-osx-font-smoothing") == null and
            std.ascii.findIgnoreCase(sheet, "-moz-box-sizing") == null and
            std.ascii.findIgnoreCase(sheet, "-moz-tab-size") == null and
            std.ascii.findIgnoreCase(sheet, "-moz-column-gap") == null and
            std.ascii.findIgnoreCase(sheet, "-moz-fit-content") == null and
            std.ascii.findIgnoreCase(sheet, "-webkit-tap-highlight-color") == null and
            std.ascii.findIgnoreCase(sheet, "-o-tab-size") == null and
            std.ascii.findIgnoreCase(sheet, "-webkit-font-smoothing") == null))) return .{};
    var rules = sheet;
    var count: StockInitialProjection = .{};
    while (true) {
        rules = rules[rules.len - std.mem.trimStart(u8, rules, css_spaces).len ..];
        if (rules.len == 0) return count;
        if (std.mem.startsWith(u8, rules, "/*")) {
            const end = std.mem.indexOfPos(u8, rules, 2, "*/") orelse return error.InvalidSyntax;
            rules = rules[end + 2 ..];
            continue;
        }
        const rule = try cascade.findRule(rules);
        var declarations = rules[rule.open + 1 .. rule.close];
        while (declarations.len != 0) {
            const end = try cascade.declarationEnd(declarations);
            const raw = declarations[0..end];
            declarations = if (end < declarations.len) declarations[end + 1 ..] else declarations[declarations.len..];
            const colon = std.mem.indexOfScalar(u8, raw, ':') orelse continue;
            const key = std.mem.trim(u8, raw[0..colon], css_spaces);
            const value = std.mem.trim(u8, raw[colon + 1 ..], css_spaces);
            const legacy_position = if (std.ascii.eqlIgnoreCase(key, "position")) try ignoredStockPosition(value) else false;
            if (fixed_capture and std.ascii.eqlIgnoreCase(key, "-webkit-tap-highlight-color") and
                std.ascii.eqlIgnoreCase(value, "rgba(0,0,0,0)"))
            {
                // Exact computed-color equivalent in this fixed stock
                // capture. Preserve the declaration slot/source length and
                // leave every nontransparent touch color fail-closed.
                const at = @intFromPtr(value.ptr) - @intFromPtr(raw.ptr);
                const token = raw[at .. at + value.len];
                @memset(token, ' ');
                @memcpy(token[0.."transparent".len], "transparent");
                continue;
            }
            const unregistered = stock_css_compat.classify(key, value);
            if (unregistered == .legacy_scroll_physics) {
                count.touch_scroll += 1;
            } else if (unregistered == .legacy_gecko_appearance) {
                count.gecko_appearance += 1;
            } else if (fixed_capture and std.ascii.eqlIgnoreCase(key, "-ms-interpolation-mode")) {
                // No property registration or alias in the pinned stock
                // Chromium comparison. Only this audited declaration at
                // the fixed HTTP capture boundary; retain other spellings.
                if (!std.ascii.eqlIgnoreCase(value, "bicubic")) continue;
                count.ms_interpolation += 1;
            } else if (fixed_capture and std.ascii.eqlIgnoreCase(key, "-moz-osx-font-smoothing")) {
                if (!std.ascii.eqlIgnoreCase(value, "grayscale")) continue;
                count.osx_smoothing += 1;
            } else if (fixed_capture and std.ascii.eqlIgnoreCase(key, "-moz-box-sizing")) {
                // Exact observed unregistered spelling in pinned Blink's
                // fixed replay only. Do not project the real WebKit alias,
                // the standard property, or any distinct declaration.
                if (!std.ascii.eqlIgnoreCase(value, "border-box")) continue;
                count.moz_box_sizing += 1;
            } else if (fixed_capture and std.ascii.eqlIgnoreCase(key, "width") and
                std.ascii.eqlIgnoreCase(value, "-moz-fit-content"))
            {
                // Pinned Chromium rejects this value even for the real
                // width property. Never translate it into fit-content: the
                // next standard declaration still wins via the real cascade.
            } else if (fixed_capture and isAny(key, &.{ "-moz-tab-size", "-o-tab-size" })) {
                // Neither is a property or an alias in stock Linux Blink.
                // Hold every shape except the captured exact legacy spelling
                // and leave the actual tab-size cascade slot untouched.
                if (!std.mem.eql(u8, value, "4")) continue;
                count.unregistered_tab_size += 1;
            } else if (fixed_capture and std.ascii.eqlIgnoreCase(key, "-webkit-font-smoothing")) {
                // The exact pinned Linux Chromium in this profile computes
                // antialiased but its raster is unchanged by the setting.
                // This is a fixed-frame projection, not a CSSOM or macOS
                // proof. Other values and support queries are untouched.
                if (!std.ascii.eqlIgnoreCase(value, "antialiased")) continue;
                count.linux_webkit_smoothing += 1;
            } else if (fixed_capture and std.ascii.eqlIgnoreCase(key, "-moz-column-gap")) {
                // Unknown property, unlike the real grid-column-gap alias.
                _ = cascade.Columns.length(value) catch continue;
            } else if (fixed_capture and std.ascii.eqlIgnoreCase(key, "-ms-user-select")) {
                // The pinned Chromium registry has no such property or alias.
                if (!std.ascii.eqlIgnoreCase(value, "none")) continue;
            } else if (isAny(key, &.{ "user-select", "-webkit-user-select", "-moz-user-select" })) {
                // No restored selection or pointer/keyboard action exists
                // in this fresh profile; do not claim mutable selection.
                if (!std.ascii.eqlIgnoreCase(value, "none")) continue;
                count.user_selection += 1;
            } else if (legacy_position) {
                // This exact legacy spelling is not recognized by the pinned Chromium.
            } else if (!retain_transitions and ((fixed_capture and typedInitialTransition(key, value)) or
                (std.ascii.eqlIgnoreCase(key, "transition") and initialTransitionSyntax(value))))
            {
                count.transitions += 1;
            } else continue;
            @memset(raw, ' ');
        }
        rules = rules[rule.close + 1 ..];
    }
}

fn certifiedDeclarationSupport(raw: []const u8) viewport_media.FeatureState {
    // The certified comparison profile does not register these proprietary
    // spellings. Both are absent from Blink's property/alias registry at
    // 158.0.8127.107; unprefixed hyphens is a separate registered property.
    // This is a property-name proof, not a value-grammar fallback. Do not
    // extrapolate to unknown prefixes, experimental standards, or aliases.
    if (std.mem.indexOfScalar(u8, raw, ':')) |colon| {
        const property = std.mem.trim(u8, raw[0..colon], css_spaces);
        if (isAny(property, &.{ "-webkit-hyphens", "-moz-orient" })) return .rejected;
    }
    return switch (cascade.declarationEvidence(raw)) {
        .supported => .supported,
        .rejected => .rejected,
        .unproven => .unproven,
    };
}

fn certifiedStockChromiumDeclarationSupport(raw: []const u8) viewport_media.FeatureState {
    if (std.mem.indexOfScalar(u8, raw, ':')) |colon| {
        const property = std.mem.trim(u8, raw[0..colon], css_spaces);
        if (isAny(property, &.{ "-moz-tab-size", "-o-tab-size", "-moz-column-gap", "-ms-user-select" })) return .rejected;
    }
    if (cascade.deferredComparisonQuery(raw)) return .supported;
    return certifiedDeclarationSupport(raw);
}

fn legacySupportsDeclaration(raw: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, raw, ':') orelse return false;
    const key = std.mem.trim(u8, raw[0..colon], css_spaces);
    const value = std.mem.trim(u8, raw[colon + 1 ..], css_spaces);
    // This site-facing query uses the actual profile capability, not just
    // accepting a value that the legacy renderer would have to refuse.
    if (isAny(key, &.{ "flex-direction", "flex-wrap", "flex-flow", "row-gap", "column-gap", "gap", "justify-content", "align-items" }) or
        (dom.eq(key, "display") and (std.ascii.findIgnoreCase(value, "flex") != null or std.ascii.findIgnoreCase(value, "grid") != null)) or
        std.ascii.startsWithIgnoreCase(key, "grid-")) return false;
    return cascade.supportsDeclaration(raw);
}

fn linkedCssPreamble(body: []const u8, profile: @FieldType(Preferences, "linked_css_byte_input")) !usize {
    const legacy = "@charset \"UTF-8\";";
    if (profile == .legacy) return if (std.mem.startsWith(u8, body, legacy)) legacy.len else 0;
    const prefix = "@charset \"";
    if (std.mem.startsWith(u8, body, prefix)) {
        // Preserve the exact zero-offset CSS preamble grammar. Only the
        // canonical UTF-8 label may differ in ASCII letter case.
        if (body.len < legacy.len or
            !std.ascii.eqlIgnoreCase(body[prefix.len..][0.."UTF-8".len], "UTF-8") or
            !std.mem.eql(u8, body[prefix.len + "UTF-8".len ..][0..2], "\";"))
            return error.UnsupportedStylesheetEncoding;
        return legacy.len;
    }
    if (profile == .other_document_encoding) for (body) |byte| {
        // Without a separate UTF-8 proof, a non-ASCII CSS byte can differ
        // under the parent’s fallback code page. Refuse rather than guess.
        if (byte >= 0x80) return error.UnsupportedStylesheetEncoding;
    };
    return 0;
}

test "only the exact linked UTF-8 preamble is admitted for encoded HTTP documents" {
    try std.testing.expectEqual(@as(usize, "@charset \"UTF-8\";".len), try linkedCssPreamble("@charset \"utF-8\";div{}", .other_document_encoding));
    try std.testing.expectEqual(@as(usize, 0), try linkedCssPreamble("@charset \"utf-8\";div{}", .legacy));
    try std.testing.expectEqual(@as(usize, 0), try linkedCssPreamble(" @charset \"UTF-8\";div{}", .utf8_document));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, linkedCssPreamble("@charset \"utf8\";div{}", .utf8_document));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, linkedCssPreamble("@charset \"iso-8859-15\";div{}", .utf8_document));
    try std.testing.expectError(error.UnsupportedStylesheetEncoding, linkedCssPreamble(".café{}", .other_document_encoding));
    try std.testing.expectEqual(@as(usize, 0), try linkedCssPreamble(".café{}", .utf8_document));
}

const css_imports = @import("css_imports.zig");

fn collectImportPrefix(
    scratch: std.mem.Allocator,
    body: []const u8,
    options: layout.Options,
    prefs: Preferences,
    loader: StylesheetLoader,
    stack: []const []const u8,
    admitted: *std.ArrayList([]const u8),
    byte_count: *usize,
    byte_limit: usize,
    occurrences: *usize,
    occurrence_limit: usize,
) !void {
    var tail: usize = 0;
    while (try css_imports.parsePrefix(body, &tail)) |rule| {
        if (rule.supports) |expression| {
            const evidence: viewport_media.CertifiedDeclarationSupport = if (prefs.reference_runtime == .chromium_158_linux_headless_stock)
                certifiedStockChromiumDeclarationSupport
            else
                certifiedDeclarationSupport;
            if (!try viewport_media.certifiedImportSupports(expression, evidence, prefs.reference_runtime))
                continue;
        }
        if (rule.media.len != 0) {
            var media_scratch: [1024]u8 = undefined;
            const media = try css_imports.mediaWithoutTrivia(rule.media, &media_scratch);
            if (!try viewport_media.matchesWithReference(media, options.width, options.height, prefs.motion, prefs.color, prefs.reference_runtime))
                continue;
        }
        if (stack.len == 5 or occurrences.* >= occurrence_limit) return error.StylesheetLimit;
        const remaining = byte_limit - byte_count.*;
        if (remaining == 0) return error.SourceLimit;
        const ceiling = @min(remaining, certified_stylesheet_byte_limit);
        const remote = try loader.load_recovered_import.?(loader.ctx, if (stack.len != 0) stack[stack.len - 1] else null, rule.href, ceiling);
        for (stack) |identity| if (std.mem.eql(u8, identity, remote.path)) return error.StylesheetImportCycle;
        if (remote.body.len > ceiling) return error.StylesheetLimit;
        if (!std.unicode.utf8ValidateSlice(remote.body) or std.mem.indexOfScalar(u8, remote.body, 0) != null)
            return error.InvalidStylesheetEncoding;
        const child = try scratch.dupe(u8, remote.body);
        byte_count.* += child.len;
        occurrences.* += 1;
        const start = try linkedCssPreamble(child, prefs.linked_css_byte_input);
        var next: [5][]const u8 = undefined;
        @memcpy(next[0..stack.len], stack);
        next[stack.len] = remote.path;
        try collectImportPrefix(scratch, child[start..], options, prefs, loader, next[0 .. stack.len + 1], admitted, byte_count, byte_limit, occurrences, occurrence_limit);
    }
    if (tail != body.len) try admitted.append(scratch, body[tail..]);
}

const CaptureClassInventory = struct {
    names: std.StringHashMapUnmanaged(void) = .empty,

    fn contains(ptr: *const anyopaque, name: []const u8) bool {
        const self: *const CaptureClassInventory = @ptrCast(@alignCast(ptr));
        return self.names.contains(name);
    }
};

fn hasScopedGuardText(sheets: []const []const u8) bool {
    for (sheets) |sheet| if (std.ascii.findIgnoreCase(sheet, "@container") != null or
        std.ascii.findIgnoreCase(sheet, "@starting-style") != null) return true;
    return false;
}

// In the legacy UTF-8 capture lane, exact semicolon-terminated ASCII
// entities may be decoded for the negative class certificate alone. Any
// unknown or ambiguous entity suppresses the entire absence capability.
fn decodeLinkedGuardClasses(scratch: std.mem.Allocator, raw: []const u8) ![]const u8 {
    const out = try scratch.alloc(u8, raw.len);
    var count: usize = 0;
    var at: usize = 0;
    while (at < raw.len) {
        if (raw[at] == '&') {
            const entity = try asciiEntity(raw[at..]) orelse return error.UnsupportedAttributeSyntax;
            out[count] = entity.byte;
            at += entity.consumed;
        } else {
            out[count] = raw[at];
            at += 1;
        }
        count += 1;
    }
    return out[0..count];
}

fn captureClassInventory(scratch: std.mem.Allocator, source: []const u8, doc: dom.Document, parsed: ?[]const NodeInfo, decoded: ?*AttributeBuffer) !?CaptureClassInventory {
    var result: CaptureClassInventory = .{};
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        const tag = styleTag(source, doc, parsed, i, decoded) catch return null;
        const raw_classes = tag.attrs.classes orelse continue;
        const classes = if (decoded == null and std.mem.indexOfScalar(u8, raw_classes, '&') != null)
            (decodeLinkedGuardClasses(scratch, raw_classes) catch return null)
        else
            raw_classes;
        var words = std.mem.tokenizeAny(u8, classes, " \t\r\n\x0c");
        while (words.next()) |name| {
            if (name.len > 160) continue; // no admitted selector can spell it
            var folded: [160]u8 = undefined;
            const key = std.ascii.lowerString(&folded, name);
            if (result.names.contains(key)) continue;
            if (result.names.count() >= 8192) return null;
            try result.names.put(scratch, try scratch.dupe(u8, key), {});
        }
    }
    return result;
}

const InitialKeyframes = @import("initial_keyframes.zig");

fn collectStyles(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, css: []u8, options: layout.Options, prefs: Preferences, parsed: ?[]const NodeInfo, loader: ?StylesheetLoader, ignored: []bool, receipt: ?*Certification, source_hash: *std.crypto.hash.sha2.Sha256, loaded_ahem: *bool, layer_plan: *author_layers.Plan, registrations: *@import("property_registration_sink.zig").Registry, initial_keyframes: ?*InitialKeyframes.Roster, container_source: ?*?[]const u8) !usize {
    var image_transcript: ?OfflineImageCapture.Transcript = if (prefs.offline_images) |images|
        OfflineImageCapture.Transcript.init(images.origin, images.document_path, source)
    else
        null;
    if (image_transcript != null and (receipt == null or loader == null or parsed != null or
        prefs.reference_runtime != .chromium_158_linux_headless_stock or !prefs.initial_pointer_outside or
        prefs.initial_focus != .fresh_scripts_off or prefs.scroll_behavior != .static_fixed_offset or
        prefs.recovered_static_html or prefs.recovered_static_xhtml or prefs.navigation_links or
        prefs.authored_container_generation != null or options.scroll_y != 0 or
        loader.?.load_recovered_import != null or loader.?.load_anonymous_capture != null))
        return error.UnprovedBackgroundCaptureScope;

    std.debug.assert(ignored.len == doc.nodes.len);
    if (loader != null and loader.?.load_recovered_import != null and
        (!prefs.recovered_static_html or prefs.recovered_static_xhtml or parsed == null or
            prefs.linked_css_byte_input == .legacy or !prefs.capture_sheet_budget or receipt == null))
        return error.UnsupportedStylesheetPolicy;
    const imported_limit: usize = if (prefs.capture_sheet_budget) limit: {
        if (receipt == null or loader == null) return error.UnsupportedStylesheetPolicy;
        break :limit if (prefs.expanded_capture_css_budget)
            max_expanded_captured_linked_stylesheets
        else
            max_captured_linked_stylesheets;
    } else max_linked_stylesheets;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();
    // The early stylesheet pass must see the same decoded attributes as
    // selectors do. Never decode stylesheet bodies or reparse emitted text.
    var resource_attrs: AttributeBuffer = undefined;
    const decoded: ?*AttributeBuffer = if (prefs.html_character_reference) |resolve| decode: {
        resource_attrs = .{
            .storage = try scratch.alloc(cascade.Attribute, @min(source.len, max_attributes)),
            .decoded = try scratch.alloc(u8, 2 * source.len),
            .html_character_reference = resolve,
        };
        break :decode &resource_attrs;
    } else null;
    var has_base = false;
    for (doc.nodes, 0..) |node, i| {
        ignored[i] = (if (node.parent) |p| ignored[p] else false) or (node.kind == .element and inert(node.value));
        if (loader != null and !ignored[i] and node.kind == .element and dom.eq(node.value, "base")) {
            if ((try styleTag(source, doc, parsed, i, decoded)).attrs.href != null) has_base = true;
        }
    }
    var admitted: std.ArrayList([]const u8) = .empty;
    // Proof mode allocated this buffer. Consume the raw aggregate in tree order.
    const source_limit = css.len;
    var raw_len: usize = 0;
    var imported: usize = 0;
    for (doc.nodes, 0..) |node, i| {
        if (ignored[i] or node.kind != .element or !isAny(node.value, &.{ "link", "style" })) continue;
        const tag = try styleTag(source, doc, parsed, i, decoded);
        const link = dom.eq(node.value, "link");
        const stock_ahem = link and prefs.pinned_ahem != null and
            std.mem.eql(u8, tag.attrs.href orelse "", ahem_resource.stylesheet_route) and
            std.ascii.eqlIgnoreCase(dom.trim(tag.attrs.rel orelse ""), "stylesheet");
        var anonymous_capture = false;
        if (link) {
            var rels = std.mem.tokenizeAny(u8, tag.attrs.rel orelse "", " \t\r\n\x0c");
            var stylesheet = false;
            var alternate = false;
            while (rels.next()) |rel| {
                stylesheet = stylesheet or dom.eq(rel, "stylesheet");
                alternate = alternate or dom.eq(rel, "alternate");
            }
            if (!stylesheet or tag.attrs.href == null) continue;
            // Missing href does not create a stylesheet request. Keep the
            // link in the DOM, and never use custom data attributes as URLs.
            // A present but empty href remains a distinct fail-closed case.
            // For pure callers keep the established external-resource boundary.
            if (loader == null and !stock_ahem) return error.UnsupportedExternalStylesheet;
            if (tag.attrs.disabled) continue;
            if (alternate or tag.attrs.title != null or tag.attrs.referrerpolicy != null or has_base)
                return error.UnsupportedStylesheetPolicy;
            if (tag.attrs.crossorigin) |mode| {
                if (!dom.eq(dom.trim(mode), "anonymous") or stock_ahem or receipt == null or
                    !prefs.capture_sheet_budget or loader == null or loader.?.load_anonymous_capture == null)
                    return error.UnsupportedStylesheetPolicy;
                anonymous_capture = true;
            }
        }
        if (tag.attrs.kind) |kind| {
            if (dom.trim(kind).len != 0 and !dom.eq(dom.trim(kind), "text/css")) continue;
        }
        const matches = if (tag.attrs.media) |media| try viewport_media.matchesWithReference(media, options.width, options.height, prefs.motion, prefs.color, if (receipt != null) prefs.reference_runtime else .unspecified) else true;
        const remaining = source_limit - raw_len;
        if (stock_ahem) {
            // This stylesheet has just one @font-face, bound by the host to
            // its original descriptor and font bytes. It updates the
            // document font registry; it has no element-cascade declarations.
            // Non-stock stylesheets still use the full regular CSS path.
            if (!matches) continue;
            if (receipt == null or prefs.text_metrics == null) return error.UncertifiedAhemResource;
            const bytes = try prefs.pinned_ahem.?.load(ahem_resource.stylesheet_route);
            if (bytes.len > remaining) return error.SourceLimit;
            if (tag.attrs.integrity) |metadata| {
                if (!(try integrity.Metadata.parse(metadata)).matches(bytes)) return error.StylesheetIntegrityMismatch;
            }
            raw_len += bytes.len;
            source_hash.update(bytes);
            loaded_ahem.* = true;
            receipt.?.pinned_ahem_loaded = true;
            continue;
        }
        var loaded_identity: ?[]const u8 = null;
        const body = body: {
            if (link) {
                // This slice loads only active sheets. It is not a network preload mechanism.
                if (!matches) continue;
                const metadata = if (tag.attrs.integrity) |declared| try integrity.Metadata.parse(declared) else null;
                const href = dom.trim(tag.attrs.href orelse return error.InvalidStylesheetReference);
                if (href.len == 0) return error.InvalidStylesheetReference;
                if (imported == imported_limit) return error.StylesheetLimit;
                if (remaining == 0) return error.SourceLimit;
                imported += 1;
                const load = if (anonymous_capture) loader.?.load_anonymous_capture.? else loader.?.load;
                const response_limit = @min(remaining, certified_stylesheet_byte_limit);
                const remote = if (loader.?.load_recovered_import) |capture| remote: {
                    const linked = try capture(loader.?.ctx, null, href, response_limit);
                    loaded_identity = linked.path;
                    break :remote linked.body;
                } else try load(loader.?.ctx, href, response_limit);
                if (remote.len > response_limit) return error.StylesheetLimit;
                if (metadata) |expected| {
                    if (!expected.matches(remote)) return error.StylesheetIntegrityMismatch;
                }
                if (!std.unicode.utf8ValidateSlice(remote) or std.mem.indexOfScalar(u8, remote, 0) != null)
                    return error.InvalidStylesheetEncoding;
                // CSS UTF-8 preamble is not a cascade statement. Integrity
                // above always used the full delivered response, preamble too.
                break :body try scratch.dupe(u8, remote);
            }
            if (parsed == null) break :body try rawStyle(source, tag.after);
            if (i + 1 == doc.nodes.len or doc.nodes[i + 1].parent != @as(u16, @intCast(i))) break :body "";
            const child = doc.nodes[i + 1];
            if (child.kind != .text or (i + 2 < doc.nodes.len and doc.nodes[i + 2].parent == @as(u16, @intCast(i)))) return error.InvalidStageTree;
            break :body child.value;
        };
        if (body.len > remaining) return error.SourceLimit;
        raw_len += body.len;
        if (matches) {
            if (image_transcript) |*transcript| transcript.append(body);
            var start: usize = 0;
            if (link) {
                start = try linkedCssPreamble(body, prefs.linked_css_byte_input);
            }
            if (loader != null and loader.?.load_recovered_import != null) {
                if (has_base) return error.UnsupportedStylesheetPolicy;
                var stack: [1][]const u8 = undefined;
                if (loaded_identity) |path| stack[0] = path;
                try collectImportPrefix(scratch, body[start..], options, prefs, loader.?, stack[0..@as(usize, if (loaded_identity == null) 0 else 1)], &admitted, &raw_len, source_limit, &imported, imported_limit);
            } else try admitted.append(scratch, body[start..]);
        }
    }
    // Resource admission is independent of the smaller supported cascade.
    // No stylesheet can be applied before all admitted bytes are verified.
    if (container_source) |raw| {
        // Reuse exact active resource admission, then borrow immutable inline bytes.
        if (admitted.items.len != 1 or loader != null or parsed != null or receipt == null)
            return error.UnprovenContainerFrame;
        raw.* = admitted.items[0];
        return 0;
    }
    if (prefs.capture_faces) |sink| {
        if (sink.prepare) |prepare|
            if (!prepare(sink.ctx, source, admitted.items)) return error.UnprovedArchiveFontFallback;
    }
    if (prefs.offline_images) |images| {
        if (!initialFocusAbsent(prefs, source) or admitted.items.len == 0)
            return error.UnprovedBackgroundCaptureScope;
        try images.prepare(image_transcript.?.finish());
    }
    if (admitted.items.len == 0) return 0;
    // Only an exact scripts-off initial capture may use absence to discard
    // an otherwise unsupported size-query guard. A future live tree must
    // get a new proof rather than reusing this immutable class inventory.
    const class_inventory = if (receipt != null and loader != null and
        prefs.capture_sheet_budget and !prefs.navigation_links and
        prefs.initial_focus == .fresh_scripts_off and prefs.reference_runtime == .chromium_158_linux_headless_stock and hasScopedGuardText(admitted.items))
        try captureClassInventory(scratch, source, doc, parsed, decoded)
    else
        null;
    const absent_classes: ?viewport_media.ClassPresence = if (class_inventory) |*classes|
        .{ .ctx = classes, .contains = CaptureClassInventory.contains }
    else
        null;
    const parsed_sheet = if (receipt == null) try scratch.create(cascade.Program) else null;
    const profile: cascade.SourceProfile = if (loader != null) .linked else .inline_only;
    var len: usize = 0;
    for (admitted.items) |body| {
        const projection: viewport_media.FeatureProjection = .{
            .reference_runtime = prefs.reference_runtime,
            .scripts_off = prefs.initial_focus == .fresh_scripts_off,
            .fixed_scroll = prefs.scroll_behavior == .static_fixed_offset,
            .outside_cursor = prefs.scroll_behavior == .static_fixed_offset and prefs.noCursorPaint(),
            .initial_keyframes = if (initial_keyframes) |roster| roster.sink() else null,
        };
        const written = if (receipt) |trace| viewport_media.flattenCertifiedWithRegistrations(
            body,
            options.width,
            options.height,
            css[len..],
            if (prefs.reference_runtime == .chromium_158_linux_headless_stock) certifiedStockChromiumDeclarationSupport else certifiedDeclarationSupport,
            prefs.motion,
            prefs.color,
            projection,
            layer_plan,
            len,
            prefs.capture_faces,
            absent_classes,
            if (prefs.reference_runtime == .chromium_158_linux_headless_stock and prefs.initial_focus == .fresh_scripts_off and
                !prefs.navigation_links and prefs.authored_container_generation == null)
                .{ .ctx = registrations, .enroll = @import("property_registration_sink.zig").Registry.enroll }
            else
                null,
        ) catch |err| switch (err) {
            error.FeatureQueryUnproven, error.UnsupportedSupports => {
                trace.blocked = .{ .rule = .{ .index = 0, .offset = len }, .reason = "FeatureQueryUnproven" };
                return error.UncertifiedStylesheet;
            },
            error.UnsupportedScrollBehaviorFeatureQuery, error.UnsupportedStaticCursorFeatureQuery => {
                trace.blocked = .{ .rule = .{ .index = 0, .offset = len }, .reason = "FeatureQueryUnproven" };
                return err;
            },
            else => return err,
        } else viewport_media.flattenWithProjection(
            body,
            options.width,
            options.height,
            css[len..],
            if (prefs.body_geometry == .standards_block_fixture) cascade.supportsDeclaration else legacySupportsDeclaration,
            prefs.motion,
            prefs.color,
            projection,
        ) catch |err| return err;
        // Each candidate sheet is independently parsed; its rules then join the
        // shared cascade in document order, not in fetch completion order.
        const part = css[len..][0..written];
        if (prefs.scroll_behavior == .static_fixed_offset) {
            if (receipt != null) source_hash.update(part);
            const projected = projectFixedScrollSheet(part) catch |err| {
                if (receipt) |trace| trace.blocked = .{ .rule = .{ .index = 0, .offset = len }, .reason = @errorName(err) };
                return err;
            };
            if (receipt) |trace| trace.fixed_scroll_declarations += projected;
            const selection_paint_absent = prefs.allowsProgrammaticCss(.selection_paint_absent);
            if (prefs.allowsProgrammaticCss(.literal_inert_metadata) and (std.ascii.findIgnoreCase(part, "transition") != null or
                std.ascii.findIgnoreCase(part, "-webkit-sticky") != null or
                stock_css_compat.mayContain(part, .legacy_scroll_physics) or
                stock_css_compat.mayContain(part, .legacy_gecko_appearance) or
                stock_css_compat.mayContain(part, .legacy_gecko_selection) or
                (selection_paint_absent and std.ascii.findIgnoreCase(part, "user-select") != null)))
            {
                const removed = projectQuietPaintMetadataSheetWithSelection(part, selection_paint_absent) catch |err| {
                    if (receipt) |trace| trace.blocked = .{ .rule = .{ .index = 0, .offset = len }, .reason = @errorName(err) };
                    return err;
                };
                if (receipt) |trace| {
                    trace.initial_transition_declarations += removed.transitions;
                    trace.stock_touch_scroll_declarations += removed.invalid_legacy_position + removed.unregistered_scroll_physics;
                    trace.stock_gecko_appearance_declarations += removed.unregistered_gecko_appearance;
                    trace.stock_gecko_selection_declarations += removed.unregistered_gecko_selection;
                    trace.initial_user_select_declarations += removed.known_selection_declarations;
                }
            }
            if (prefs.noCursorPaint()) {
                const cursor = certifyStaticCursorSheet(part) catch |err| {
                    if (receipt) |trace| trace.blocked = .{ .rule = .{ .index = 0, .offset = len }, .reason = @errorName(err) };
                    return err;
                };
                if (receipt) |trace| {
                    trace.static_cursor_declarations += cursor;
                    if (prefs.initial_pointer_outside and prefs.reference_runtime == .chromium_158_linux_headless_stock and
                        prefs.body_geometry == .standards_block_fixture and parsed == null and initialFocusAbsent(prefs, source))
                    {
                        const fixed_capture = prefs.capture_sheet_budget and loader != null and !prefs.navigation_links and !prefs.recovered_static_html;
                        // Preserve literal as well as variable transition
                        // declarations for the separately admitted immutable
                        // compiler lane rather than masking raw CSS.
                        const retain_transitions = fixed_capture and options.scroll_y == 0 and
                            prefs.authored_container_generation == null and !prefs.recovered_static_xhtml and
                            if (prefs.capture_faces) |sink| sink.prepare != null and sink.complete != null else false;
                        const projection_counts = projectStockInitialSheetFor(part, fixed_capture, retain_transitions) catch |err| {
                            trace.blocked = .{ .rule = .{ .index = 0, .offset = len }, .reason = @errorName(err) };
                            return err;
                        };
                        trace.stock_touch_scroll_declarations += projection_counts.touch_scroll;
                        trace.stock_gecko_appearance_declarations += projection_counts.gecko_appearance;
                        trace.stock_unregistered_tab_size_declarations += projection_counts.unregistered_tab_size;
                        trace.initial_transition_declarations += projection_counts.transitions;
                        trace.initial_user_select_declarations += projection_counts.user_selection;
                    }
                }
            }
        }
        if (parsed_sheet) |sheet| try cascade.parseInto(part, profile, sheet);
        len += written;
    }
    if (prefs.capture_faces) |sink| {
        if (sink.complete) |complete|
            if (!complete(sink.ctx)) return error.IncompleteArchiveFontFallback;
    }
    return len;
}

/// Strict fixture subset: explicit layout blocks and controls, normal ASCII
/// layout, simple compound selectors, no script or external resources.
/// Errors leave the existing frame untouched.
pub fn build(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, out: *Frame) !void {
    return buildWithStyles(allocator, source, options, null, out);
}

pub fn buildWithStyles(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, loader: ?StylesheetLoader, out: *Frame) !void {
    return buildWithMotion(allocator, source, options, .no_preference, loader, out);
}

pub fn buildWithMotion(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, motion: MotionPreference, loader: ?StylesheetLoader, out: *Frame) !void {
    return buildWithCertificate(allocator, source, options, motion, loader, null, out);
}

pub fn buildWithCertificate(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, motion: MotionPreference, loader: ?StylesheetLoader, receipt: ?*Certification, out: *Frame) !void {
    return buildWithPreferences(allocator, source, options, .{ .motion = motion }, loader, receipt, out);
}

fn blockNamedDocumentScope(trace: *Certification, reason: []const u8) error{UncertifiedStylesheet} {
    trace.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = reason };
    return error.UncertifiedStylesheet;
}

fn blockDocumentScope(trace: *Certification) error{UncertifiedStylesheet} {
    return blockNamedDocumentScope(trace, "DocumentScopeUnproven");
}

fn passiveScopeAttributes(source: []const u8, node: dom.Node) bool {
    var attributes: [32]cascade.Attribute = undefined;
    var decoded: [512]u8 = undefined;
    var buffer: AttributeBuffer = .{ .storage = &attributes, .decoded = &decoded };
    _ = opening(source, node.value, &buffer) catch return false;
    for (attributes[0..buffer.used]) |attr| {
        if (isAny(attr.name, &.{ "id", "class" }) or std.ascii.startsWithIgnoreCase(attr.name, "data-")) continue;
        return false;
    }
    return true;
}

/// Limited static HTML scope admission. Retain hosts in the live selector
/// tree, but never hand ordinary template contents to the cascade, resource
/// loader, layout, or action planner. The strict source tree and its original
/// byte slices have already been validated. Other insertion modes and
/// declarative shadow or browsing contexts are not covered by this proof.
fn isolateDocumentScopes(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, admit_body_fallback: bool, trace: *Certification) !?dom.Document {
    var needs_projection = false;
    for (doc.nodes) |node| {
        if (node.kind == .element and isAny(node.value, &.{ "noscript", "template", "iframe", "object", "embed" })) {
            needs_projection = true;
            break;
        }
    }
    if (!needs_projection) return null;

    const remap = try allocator.alloc(?u16, doc.nodes.len);
    @memset(remap, null);
    defer allocator.free(remap);
    var kept: std.ArrayList(dom.Node) = .empty;
    errdefer kept.deinit(allocator);
    var ordinary_template: ?usize = null;
    var empty_head_noscript: ?usize = null;
    var passive_body_noscript: ?usize = null;
    for (doc.nodes, 0..) |node, i| {
        if (ordinary_template) |ancestor| {
            if (isDescendant(doc, i, ancestor)) {
                // These bounded fragment nodes cannot create a document,
                // stylesheet scope, scripting state, or active resource.
                if (node.kind == .element and !isAny(node.value, &.{
                    "div",    "span",           "p",   "details", "summary", "details-dialog",
                    "button", "clipboard-copy", "svg", "path",
                })) return blockDocumentScope(trace);
                continue;
            }
            ordinary_template = null;
        }
        if (empty_head_noscript) |ancestor| {
            if (isDescendant(doc, i, ancestor)) {
                if (node.kind != .text or dom.trim(node.value).len != 0) return blockDocumentScope(trace);
                // Head noscript's allowed whitespace is part of its real DOM,
                // not template content. Preserve it for selector semantics.
            } else empty_head_noscript = null;
        }
        if (passive_body_noscript) |ancestor| {
            if (isDescendant(doc, i, ancestor)) {
                if (node.kind == .element) {
                    if (isAny(node.value, &.{ "img", "source", "picture", "iframe", "embed", "object", "video", "audio", "link", "script", "style" }))
                        return blockNamedDocumentScope(trace, "NoscriptFallbackResourceUnproven");
                    const parent = node.parent orelse return blockNamedDocumentScope(trace, "NoscriptFallbackMarkupUnproven");
                    const parent_tag = doc.nodes[parent].value;
                    const permitted_shape = if (isAny(node.value, &.{ "div", "p" }))
                        isAny(parent_tag, &.{ "noscript", "div" })
                    else if (isAny(node.value, &.{ "span", "b", "strong" }))
                        isAny(parent_tag, &.{ "p", "span", "b", "strong" })
                    else
                        false;
                    // A balanced source tree is not sufficient to prove
                    // HTML tree construction across illegal flow/phrasing
                    // mixtures, e.g. p>div would close the paragraph.
                    if (!permitted_shape or !passiveScopeAttributes(source, node))
                        return blockNamedDocumentScope(trace, "NoscriptFallbackMarkupUnproven");
                }
            } else passive_body_noscript = null;
        }
        if (node.kind == .element and isAny(node.value, &.{ "iframe", "object", "embed" }))
            return blockDocumentScope(trace);
        if (node.kind == .element and isAny(node.value, &.{ "template", "noscript" })) {
            // No shadowroot*, event, URL, or style attributes on scope hosts.
            if (!passiveScopeAttributes(source, node)) return blockDocumentScope(trace);
            const parent = node.parent orelse return blockDocumentScope(trace);
            const host = doc.nodes[parent];
            const in_head = dom.eq(host.value, "head");
            if (dom.eq(node.value, "noscript")) {
                if (in_head) {
                    empty_head_noscript = i;
                } else {
                    if (!admit_body_fallback) return blockDocumentScope(trace);
                    passive_body_noscript = i;
                }
            } else {
                ordinary_template = i;
            }
            // Keep this separate from table, select, foreign, and legacy
            // special insertion modes, where parentage can differ.
            var ancestor: ?u16 = parent;
            var found_scope = false;
            while (ancestor) |at| : (ancestor = doc.nodes[at].parent) {
                const entry = doc.nodes[at];
                if (isAny(entry.value, &.{ "head", "body" })) {
                    const html = entry.parent orelse return blockDocumentScope(trace);
                    if (!dom.eq(doc.nodes[html].value, "html") or doc.nodes[html].parent != null)
                        return blockDocumentScope(trace);
                    found_scope = true;
                    break;
                }
                if (!isAny(entry.value, &.{
                    "div", "main", "header", "footer", "article", "section", "aside", "nav",
                }) and (std.mem.indexOfScalar(u8, entry.value, '-') == null or std.mem.indexOfScalar(u8, entry.value, ':') != null))
                    return blockDocumentScope(trace);
            }
            if (!found_scope) return blockDocumentScope(trace);
        }
        var live = node;
        live.parent = if (node.parent) |parent| remap[parent] else null;
        if (node.parent != null and live.parent == null) return blockDocumentScope(trace);
        remap[i] = @intCast(kept.items.len);
        try kept.append(allocator, live);
    }
    return .{ .nodes = try kept.toOwnedSlice(allocator) };
}

pub fn buildWithPreferences(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: Preferences, loader: ?StylesheetLoader, receipt: ?*Certification, out: *Frame) !void {
    if (prefs.recovered_static_html or prefs.recovered_static_xhtml or
        (loader != null and loader.?.load_recovered_import != null)) return error.InvalidStageTree;
    if (prefs.html_character_reference != null and
        (prefs.linked_css_byte_input == .legacy or receipt == null or loader == null or
            prefs.initial_focus != .unproved or prefs.navigation_links))
        return error.UnsupportedCharacterReferenceScope;
    if (prefs.programmatic_document != null and
        (!prefs.plain_root_programmatic or prefs.plain_root_wheel or prefs.initial_pointer_outside or
            prefs.initial_focus != .unproved or receipt == null or loader == null or
            prefs.navigation_links or prefs.authored_container_generation != null or
            prefs.scroll_behavior != .static_fixed_offset or prefs.reference_runtime != .chromium_158_linux_headless_stock))
        return error.UnsupportedProgrammaticCursorScope;
    if (prefs.programmatic_document) |proof| {
        if (!proof.matchesSource(source)) return error.UnsupportedProgrammaticRootOrigin;
    }
    if (prefs.initial_pointer_outside and
        (receipt == null or prefs.scroll_behavior != .static_fixed_offset or options.scroll_y != 0))
        return error.UnsupportedInitialPointerScope;
    if (prefs.initial_focus != .unproved and
        (receipt == null or !prefs.initial_pointer_outside or prefs.navigation_links or
            prefs.scroll_behavior != .static_fixed_offset or options.scroll_y != 0))
        return error.UnsupportedInitialFocusScope;
    const standards_body = prefs.body_geometry == .standards_block_fixture;
    if (prefs.navigation_links and (receipt == null or !standards_body or prefs.text_metrics == null))
        return error.UnsupportedNavigationLinkScope;
    if (prefs.text_metrics != null and !standards_body) return error.UnsupportedTrustedTypographyScope;
    if (standards_body and (options.outer != 0 or options.padding != 0 or options.gap != 0))
        return error.UnsupportedBodyGeometryOptions;
    // Strict standards snapshot only. Quirks changes class/ID matching.
    if (receipt) |trace| {
        if (prefs.text_metrics != null)
            trace.scope = if (prefs.scroll_behavior == .static_fixed_offset)
                "static-css-admission-v1/standards-body/trusted-typography/fixed-scroll-offset"
            else
                "static-css-admission-v1/standards-body/trusted-typography"
        else if (standards_body)
            trace.scope = if (prefs.scroll_behavior == .static_fixed_offset)
                "static-css-admission-v1/standards-body/fixed-scroll-offset"
            else
                "static-css-admission-v1/standards-body"
        else if (prefs.scroll_behavior == .static_fixed_offset)
            trace.scope = "static-css-admission-v1/fixed-scroll-offset";
        const beginning = std.mem.trimStart(u8, source, " \t\r\n\x0c");
        if (!std.ascii.startsWithIgnoreCase(beginning, "<!doctype html>")) {
            trace.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = "StandardsDoctypeRequired" };
            return error.UncertifiedStylesheet;
        }
    }
    if (standards_body and !std.ascii.startsWithIgnoreCase(std.mem.trimStart(u8, source, css_spaces), "<!doctype html>"))
        return error.UnsupportedBodyGeometryDocument;
    const doc = try dom.parse(allocator, source, .{ .bytes = max_input, .nodes = max_snapshot_nodes, .depth = 64 });
    defer doc.deinit(allocator);
    if (receipt) |trace| {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
        trace.document_sha256 = std.fmt.bytesToHex(digest, .lower);
        if (try isolateDocumentScopes(allocator, source, doc, standards_body and !prefs.navigation_links, trace)) |projected| {
            defer projected.deinit(allocator);
            return buildDocument(allocator, source, projected, null, options, prefs, loader, receipt, out);
        }
    }
    try buildDocument(allocator, source, doc, null, options, prefs, loader, receipt, out);
}

/// Only the certified read-only browser parser projection uses this API.
/// Text and attributes are DOM values; original source stays bound to its receipt.
pub fn buildCertifiedRecoveredTree(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, attrs: []const TreeAttrs, options: layout.Options, prefs: Preferences, receipt: *Certification, out: *Frame) !void {
    return buildCertifiedRecoveredTreeWithCapture(allocator, source, doc, attrs, options, prefs, null, receipt, out);
}

pub fn buildCertifiedRecoveredTreeWithCapture(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, attrs: []const TreeAttrs, options: layout.Options, prefs: Preferences, capture: ?StylesheetLoader, receipt: *Certification, out: *Frame) !void {
    if (capture) |authority| {
        if (!prefs.recovered_static_html or !prefs.capture_sheet_budget or prefs.linked_css_byte_input == .legacy or
            prefs.html_character_reference != null or authority.load_anonymous_capture != null) return error.InvalidStageTree;
    }
    if (prefs.recovered_static_html == prefs.recovered_static_xhtml or prefs.navigation_links or prefs.initial_pointer_outside or prefs.initial_focus != .unproved or
        prefs.scroll_behavior != .reject or prefs.body_geometry != .standards_block_fixture or
        options.outer != 0 or options.padding != 0 or options.gap != 0 or options.scroll_y != 0 or
        doc.nodes.len == 0 or doc.nodes.len > max_snapshot_nodes or attrs.len != doc.nodes.len)
        return error.InvalidStageTree;
    for (doc.nodes, attrs, 0..) |node, props, i| {
        if (node.parent) |parent| {
            if (parent >= i or doc.nodes[parent].kind != .element) return error.InvalidStageTree;
        } else if (i != 0 or node.kind != .element or !dom.eq(node.value, "html")) return error.InvalidStageTree;
        if (props.hidden_override != null or (node.kind == .text and props.attributes.len != 0)) return error.InvalidStageTree;
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    receipt.document_sha256 = std.fmt.bytesToHex(digest, .lower);
    receipt.scope = if (prefs.recovered_static_xhtml)
        (if (prefs.text_metrics == null)
            "static-css-admission-v1/standards-body/static-xhtml"
        else
            "static-css-admission-v1/standards-body/static-xhtml/trusted-typography")
    else if (prefs.text_metrics == null)
        "static-css-admission-v1/standards-body/recovered-html"
    else
        "static-css-admission-v1/standards-body/recovered-html/trusted-typography";
    try buildDocument(allocator, source, doc, attrs, options, prefs, capture, receipt, out);
}

/// Source-bound CSS raw text witness from the actual authored style start tag.
pub fn recoveredStyleBytes(source: []const u8, start: usize, after: usize) ![]const u8 {
    if (start >= after or after > source.len or after - start < 7 or
        !std.ascii.startsWithIgnoreCase(source[start..after], "<style") or
        !isAny(source[start + 6 .. start + 7], &.{ ">", " ", "\t", "\r", "\n", "\x0c" }))
        return error.UnverifiedRecoveredStylesheet;
    return rawStyle(source, after);
}

/// Lay out one caller-owned, validated projection without reading HTML bytes.
/// The caller keeps slices alive during this call; Frame retains none of them.
pub fn buildTree(allocator: std.mem.Allocator, doc: dom.Document, attrs: []const TreeAttrs, options: layout.Options, out: *Frame) !void {
    return buildTreeWithStyles(allocator, doc, attrs, options, null, out);
}

pub fn buildTreeWithStyles(allocator: std.mem.Allocator, doc: dom.Document, attrs: []const TreeAttrs, options: layout.Options, loader: ?StylesheetLoader, out: *Frame) !void {
    if (doc.nodes.len == 0 or doc.nodes.len > max_staged_nodes or attrs.len != doc.nodes.len) return error.InvalidStageTree;
    for (doc.nodes, attrs, 0..) |node, props, i| {
        if (node.parent) |parent| {
            if (parent >= i or doc.nodes[parent].kind != .element) return error.InvalidStageTree;
        }
        if (node.kind == .text and (props.attributes.len != 0 or props.hidden_override != null)) return error.InvalidStageTree;
    }
    try buildDocument(allocator, "", doc, attrs, options, .{}, loader, null, out);
}

const Presence = struct {
    nodes: []const NodeInfo,
    topology: ?dom.Document = null,
    archive_marker_topology: ?dom.Document = null,
    tags: certified.TypeAnchors,
    source: []const u8,
    classes: std.StringHashMapUnmanaged(void) = .empty,
    ids: std.StringHashMapUnmanaged(void) = .empty,
    classes_unknown: bool = false,
    ids_unknown: bool = false,
    recovered: bool = false,

    fn add(allocator: std.mem.Allocator, map: *std.StringHashMapUnmanaged(void), unknown: *bool, value: []const u8, full_decoding: bool) !void {
        if (unknown.* or value.len == 0) return;
        if ((!full_decoding and std.mem.indexOfScalar(u8, value, '&') != null) or map.count() >= 8192) {
            // Unhandled character references and the budget ceiling can
            // only prevent a proof. They cannot make an anchor absent.
            unknown.* = true;
            return;
        }
        try map.put(allocator, value, {});
    }

    fn init(allocator: std.mem.Allocator, nodes: []const NodeInfo, source: []const u8, recovered: bool, control_anchors: bool, explicit_closed_anchors: bool, complete_class_decoder: bool) !Presence {
        var self: Presence = .{ .nodes = nodes, .tags = certified.TypeAnchors.fromScopedStaticHtml(source, control_anchors, explicit_closed_anchors), .source = source, .recovered = recovered };
        for (nodes) |node| {
            const element = node.element orelse continue;
            for (element.classes) |class| try add(allocator, &self.classes, &self.classes_unknown, class, complete_class_decoder);
            if (element.id) |id| try add(allocator, &self.ids, &self.ids_unknown, id, false);
        }
        return self;
    }

    fn markerAncestryPossible(ptr: *const anyopaque, class: []const u8, list: []const u8) bool {
        return descendantAncestryPossible(ptr, class, list, "li");
    }

    fn descendantAncestryPossible(ptr: *const anyopaque, class: []const u8, intermediate: []const u8, subject: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        const doc = self.archive_marker_topology orelse return true;
        if (self.nodes.len != doc.nodes.len or self.recovered) return true;
        var budget: usize = 64 * 4096;
        for (self.nodes, 0..) |node, i| {
            const element = node.element orelse continue;
            if (!dom.eq(element.tag, subject)) continue;
            var parent = doc.nodes[i].parent;
            var found_list = false;
            while (parent) |j| : (parent = doc.nodes[j].parent) {
                if (budget == 0) return true;
                budget -= 1;
                const ancestor = self.nodes[j];
                const element_above = ancestor.element orelse continue;
                if (found_list) {
                    if (std.mem.indexOfScalar(u8, ancestor.attrs.classes orelse "", '&') != null) return true;
                    for (element_above.classes) |cl| if (std.ascii.eqlIgnoreCase(cl, class)) return true;
                }
                if (dom.eq(element_above.tag, intermediate)) found_list = true;
            }
        }
        return false;
    }

    fn matchesQuietBoundedClasses(ptr: *const anyopaque, chain: @import("selector_reach.zig").BoundedChain) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        // Necessary condition only: every class conjunction occurs on
        // some element. Never assume the legacy tree's parent or adjacency
        // relationships, and never inspect form checkedness here.
        for (chain.parts[0..chain.count]) |part| {
            const found = for (self.nodes) |node| {
                const element = node.element orelse continue;
                for (part.classes[0..part.class_count]) |name| {
                    for (element.classes) |value| {
                        if (std.ascii.eqlIgnoreCase(name, value)) break;
                    } else break;
                } else break true;
            } else false;
            if (!found) return false;
        }
        return true;
    }

    fn matchesBoundedChain(ptr: *const anyopaque, chain: @import("selector_reach.zig").BoundedChain) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        const doc = self.topology orelse return true;
        // A previous element stays under the same parent. A direct child
        // step never searches higher or crosses a non-element tree root.
        for (self.nodes, 0..) |node, i| {
            if (node.element == null) continue;
            var element = &self.nodes[i].element.?;
            var parent = doc.nodes[i].parent;
            var remaining = chain.count;
            while (remaining != 0) {
                remaining -= 1;
                const part = chain.parts[remaining];
                if (!matchesChainPart(element.*, part)) break;
                switch (part.relation) {
                    .root => return true,
                    .adjacent => element = element.previous_element orelse break,
                    .child => {
                        const p = parent orelse break;
                        if (self.nodes[p].element == null) break;
                        element = &self.nodes[p].element.?;
                        parent = doc.nodes[p].parent;
                    },
                }
            }
        }
        return false;
    }

    fn matchesChainPart(element: cascade.Element, part: @import("selector_reach.zig").BoundedChain.Part) bool {
        for (part.classes[0..part.class_count]) |name| {
            for (element.classes) |value| {
                if (std.ascii.eqlIgnoreCase(name, value)) break;
            } else return false;
        }
        // Unmodeled radios/options are possible matches, not false.
        if (part.state == .checked) return element.checked or element.checked_unproved;
        return true;
    }

    fn containsAttributeName(ptr: *const anyopaque, name: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        return certified.staticHtmlMayContainAttribute(self.source, name);
    }

    fn quietNoListAttribute(_: *const anyopaque, name: []const u8) bool {
        // Only [list] may use the distinct quiet-host proof. The legacy
        // broader attribute absence callback retains its own scope.
        return !std.ascii.eqlIgnoreCase(name, "list");
    }

    fn containsExactAttribute(ptr: *const anyopaque, name: []const u8, value: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        for (self.nodes) |node| {
            const element = node.element orelse continue;
            for (element.attributes) |attribute| {
                if (!std.ascii.eqlIgnoreCase(attribute.name, name)) continue;
                // A character reference not understood by the source
                // parser can only remove certainty, never prove absence.
                if (std.mem.indexOfScalar(u8, attribute.value, '&') != null or std.mem.eql(u8, attribute.value, value)) return true;
            }
        }
        return false;
    }

    fn recoveredContainsTag(self: *const Presence, value: []const u8) bool {
        for (self.nodes) |node| if (node.element) |element| {
            if (std.ascii.eqlIgnoreCase(element.tag, value)) return true;
        };
        return false;
    }

    fn contains(ptr: *const anyopaque, kind: certified.Kind, value: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        return switch (kind) {
            .tag => self.tags.couldContain(value) or (self.recovered and self.recoveredContainsTag(value)),
            .class => self.classes_unknown or self.classes.contains(value),
            .id => self.ids_unknown or self.ids.contains(value),
        };
    }
};

const dashboard_abbreviation_rule =
    "abbr[title]{-webkit-text-decoration:underline dotted;text-decoration:underline dotted;" ++
    "cursor:help;-webkit-text-decoration-skip-ink:none;text-decoration-skip-ink:none}";

test "static certificate omits exact absent abbreviation rule and records type proof" {
    const source = "<!doctype html><style>" ++ dashboard_abbreviation_rule ++
        "p{color:red}</style><p>Ready</p>";
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithCertificate(std.testing.allocator, source, test_options, .no_preference, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 2), receipt.rules_examined);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_type_absence);
    try std.testing.expectEqual(@as(usize, 1), receipt.absentTrace()[0].index);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, frame.boxes[0].color.?);
}

test "static type proof retains a reachable or ambiguous abbreviation and leaves prior frame" {
    var frame: Frame = .{};
    try build(std.testing.allocator, "<p>Prior</p>", test_options, &frame);
    const controls = [_][]const u8{
        "<AbBr title='Included'>AB</AbBr>",
        "<abbr hidden title='Hidden'>AB</abbr>",
        "<!-- <abbr only a comment> --><p>Other</p>",
        "<abbreviation>Other longer prefix</abbreviation>",
        "<script>const witness = '<abbr raw text>';</script><p>Other</p>",
    };
    for (controls) |body| {
        var buffer: [512]u8 = undefined;
        const source = try std.fmt.bufPrint(&buffer, "<!doctype html><style>{s}</style>{s}", .{ dashboard_abbreviation_rule, body });
        var receipt: Certification = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithCertificate(
            std.testing.allocator,
            source,
            test_options,
            .no_preference,
            null,
            &receipt,
            &frame,
        ));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_type_absence);
        // The invalid prefixed property no longer masks the unsupported
        // standard dotted decoration. The reachable rule still refuses.
        try std.testing.expectEqualStrings("UnsupportedValue", receipt.blocked.?.reason);
        try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    }
}

test "static type proof cannot omit implied parser tags or reachable selector list branches" {
    const controls = [_][]const u8{
        "<!doctype html><style>body{unknown-proof-property:red}</style><main></main>",
        "<!doctype html><style>p{unknown-proof-property:red}</style><main></main>",
        "<!doctype html><style>br{unknown-proof-property:red}</style><main></main>",
        "<!doctype html><style>tbody{unknown-proof-property:red}</style><table><tr><td>Item</td></tr></table>",
        "<!doctype html><style>img{unknown-proof-property:red}</style><image src=x></image>",
        "<!doctype html><style>abbr[title],p{unknown-proof-property:red}</style><p>Reachable</p>",
        "<!doctype html><style>widget{unknown-proof-property:red}</style><p>Unknown local name</p>",
    };
    var frame: Frame = .{};
    for (controls) |source| {
        var receipt: Certification = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithCertificate(std.testing.allocator, source, test_options, .no_preference, null, &receipt, &frame));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_type_absence);
        try std.testing.expectEqualStrings("UnsupportedProperty", receipt.blocked.?.reason);
    }
}

test "fixed certified first frame omits only the real positive Bootstrap hover selector" {
    const css =
        "<!doctype html><style>a{color:red}" ++
        "a:hover{--bs-link-color-rgb:var(--bs-link-hover-color-rgb)}" ++
        "</style><p><a>Ready</a></p>";
    const base: Preferences = .{ .scroll_behavior = .static_fixed_offset };
    var frame: Frame = .{};
    var trace: Certification = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(std.testing.allocator, css, test_options, base, null, &trace, &frame));
    try std.testing.expectEqualStrings("UnsupportedSelector", trace.blocked.?.reason);
    try std.testing.expect(!trace.initial_pointer_outside);

    const initial: Preferences = .{ .scroll_behavior = .static_fixed_offset, .initial_pointer_outside = true };
    trace = .{};
    try buildWithPreferences(std.testing.allocator, css, test_options, initial, null, &trace, &frame);
    try std.testing.expect(trace.initial_pointer_outside);
    try std.testing.expectEqual(@as(usize, 1), trace.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 1), trace.rules_requiring_initial_pointer_absence);
    try std.testing.expectEqual(@as(usize, 0), trace.rules_requiring_type_absence);
    try std.testing.expectEqual(@as(usize, 2), trace.absentTrace()[0].index);
    try std.testing.expectEqualStrings("Ready", frame.label(frame.boxes[0].geometry.id).?);
    var shifted = test_options;
    shifted.scroll_y = 1;
    try std.testing.expectError(error.UnsupportedInitialPointerScope, buildWithPreferences(std.testing.allocator, css, shifted, initial, null, &trace, &frame));
    try std.testing.expectError(error.UnsupportedInitialPointerScope, buildWithPreferences(std.testing.allocator, css, test_options, initial, null, null, &frame));
    try std.testing.expectError(error.UnsupportedInitialPointerScope, buildWithPreferences(std.testing.allocator, css, test_options, .{ .initial_pointer_outside = true }, null, &trace, &frame));
}

test "fixed outside-pointer premise cannot omit negative, complex, or malformed hover branches" {
    const cases = [_][]const u8{
        "<!doctype html><style>a:not(:hover){color:blue}</style><p><a>Ready</a></p>",
        "<!doctype html><style>a:hover,p{unknown-proof-property:blue}</style><p><a>Ready</a></p>",
        "<!doctype html><style>a:not([href],[class]):hover,p{color:blue}</style><p><a>Ready</a></p>",
        "<!doctype html><style>a:hover p{color:blue}</style><p><a>Ready</a></p>",
    };
    var frame: Frame = .{};
    const prefs: Preferences = .{ .scroll_behavior = .static_fixed_offset, .initial_pointer_outside = true };
    for (cases) |css| {
        var trace: Certification = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(std.testing.allocator, css, test_options, prefs, null, &trace, &frame));
        try std.testing.expectEqual(@as(usize, 0), trace.rules_requiring_initial_pointer_absence);
        try std.testing.expectEqual(@as(usize, 0), trace.selector_branches_pruned_for_initial_pointer);
        try std.testing.expectEqualStrings(if (std.mem.indexOf(u8, css, "unknown-proof-property") != null)
            "UnsupportedProperty"
        else
            "UnsupportedSelector", trace.blocked.?.reason);
    }
}

const BodyFlow = struct {
    margin: layout.Margins,
    padding: layout.Insets,
    width: u32,
    fixed_height: ?u32,
    height_bounds: layout.HeightBounds,
    viewport_overflow_visible: bool,

    fn fromStyle(style: cascade.Style, viewport_width: u32) !BodyFlow {
        if (hasBackgroundImage(style)) return error.UnsupportedBackgroundSvgScope;
        if (style.height != null and style.height.? == .fractional_px) return error.UnsupportedFractionalGeometry;
        if (stretchFor(style).any()) return error.UnsupportedBodyGeometry;
        if (style.hasColumns() or (style.column_span orelse .none) == .all) return error.UnsupportedMulticolScope;
        if ((style.float orelse .none) != .none or (style.clear orelse .none) != .none) return error.UnsupportedFloatScope;
        if (preferredAspectRatio(style) != null) return error.UnsupportedAspectRatio;
        if (hasTranslation(style)) return error.UnsupportedTranslationScope;
        if (style.hasCornerPaint()) return error.UnsupportedCornerPaintScope;
        if ((style.position orelse .static) != .static) return error.UnsupportedPositionContainingBlock;
        if ((style.display != null and style.display != .block) or
            style.min_width != null or style.max_width != null or hasPhysicalBorder(style) or
            (style.borders == null and (style.border_width != null or style.border_color != null)))
            return error.UnsupportedBodyGeometry;
        if ((style.opacity orelse 1) != 1) return error.UnsupportedOpacityGroup;
        var margin: layout.Margins = .{
            .top = try resolveMargin(style.margin_top, 8, viewport_width),
            .right = try resolveMargin(style.margin_right, 8, viewport_width),
            .bottom = try resolveMargin(style.margin_bottom, 8, viewport_width),
            .left = try resolveMargin(style.margin_left, 8, viewport_width),
        };
        if (margin.left < 0 or margin.right < 0) return error.UnsupportedBodyGeometry;
        const padding = try percentagePaddingFor(style).resolve(paddingFor(style, 0) orelse .{}, viewport_width);
        inline for (.{ margin.top, margin.right, margin.bottom, margin.left, padding.top, padding.right, padding.bottom, padding.left }) |edge| {
            if (@abs(edge) > layout.max_viewport_axis) return error.UnsupportedBodyGeometry;
        }
        const extra_width = padding.left + padding.right;
        const available = @as(i64, viewport_width) - margin.left - margin.right - extra_width;
        if (available <= 0) return error.UnsupportedBodyGeometry;
        const border_box = style.box_sizing == .border_box;
        const width = if (style.width) |specified| switch (specified) {
            .percent => |percent| blk: {
                const scaled = @as(u64, viewport_width) * percent;
                if (scaled % 100 != 0 or scaled / 100 > layout.max_viewport_axis) return error.UnsupportedBodyGeometry;
                const percent_width: u32 = @intCast(scaled / 100);
                break :blk if (border_box) percent_width -| extra_width else percent_width;
            },
            .px => |px| if (border_box)
                std.math.sub(u32, px, extra_width) catch return error.UnsupportedBodyGeometry
            else
                px,
            .min_content, .max_content, .fit_content, .stretch, .fractional_px, .fractional_percent => return error.UnsupportedBodyGeometry,
        } else @as(u32, @intCast(available));
        if (width == 0 or width > available) return error.UnsupportedBodyGeometry;
        const auto: layout.AutoMargins = .{ .left = marginIsAuto(style.margin_left), .right = marginIsAuto(style.margin_right) };
        margin.left += @intCast(try auto.leftOffset(available - width));
        const extra_height = padding.top + padding.bottom;
        const sizing: layout.BoxSizing = if (border_box) .border_box else .content_box;
        // The unadorned HTML root is auto-height in this profile. The body
        // therefore has no definite root height basis for percentage sizing.
        const bounds = try layout.HeightBounds.resolve(heightBound(style.min_height), heightBound(style.max_height), null, sizing, extra_height);
        const specified_height = try layout.resolveHeightBound(heightBound(style.height), null, sizing, extra_height);
        return .{
            .margin = margin,
            .padding = padding,
            .width = width,
            .fixed_height = bounds.definite(specified_height),
            .height_bounds = bounds,
            .viewport_overflow_visible = (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible,
        };
    }

    fn apply(self: BodyFlow, blocks: []const layout.Block, opt: layout.Options, boxes: []layout.Box, lines: []layout.Line, body: *?layout.Rect, body_precise: *?layout.VerticalGeometry) !layout.Result {
        return self.applyMeasured(blocks, opt, boxes, lines, body, body_precise, 0, null);
    }

    fn applyMeasured(self: BodyFlow, blocks: []const layout.Block, opt: layout.Options, boxes: []layout.Box, lines: []layout.Line, body: *?layout.Rect, body_precise: *?layout.VerticalGeometry, generation: u64, measurements: ?[]layout.InlineMeasurement) !layout.Result {
        // A small fixed body must not hide a bad viewport width or scroll.
        _ = try layout.measure(&.{}, opt);
        var local = opt;
        local.width = self.width;
        local.scroll_y = 0;
        local.containing_height = self.fixed_height;
        local.margin_collapse = .{ .before = self.padding.top == 0, .after = self.padding.bottom == 0 and self.fixed_height == null };
        var result = if (measurements) |actual|
            try layout.layoutWithInlineMeasurements(blocks, local, boxes, lines, generation, actual)
        else
            try layout.layout(blocks, local, boxes, lines);
        const scale = layout.subpixels_per_px;
        const used_content_64 = result.document_height_64 orelse result.document_height * scale;
        const content_height_64 = self.height_bounds.used(self.fixed_height, used_content_64) catch return error.UnsupportedBodyGeometryOverflow;
        if (self.height_bounds.min != 0 and result.collapses_through and result.collapsed_after.value() != 0)
            return error.UnsupportedBodyGeometry;
        const collapses_through = result.collapses_through and content_height_64 == 0;
        const body_height_64 = @as(u64, content_height_64) + (self.padding.top + self.padding.bottom) * scale;
        const leading = result.collapsed_before.include(self.margin.top);
        const trailing = result.collapsed_after.include(self.margin.bottom);
        const margin_top = if (collapses_through) leading.merge(trailing).value() else leading.value();
        const margin_bottom = if (collapses_through) 0 else trailing.value();
        const raw_flow_height_64 = (@as(i64, margin_top) + margin_bottom) * scale + @as(i64, @intCast(body_height_64));
        const flow_height_64 = @max(0, raw_flow_height_64);
        if (margin_top < 0 or flow_height_64 > layout.max_document_height * scale)
            return error.UnsupportedBodyGeometry;
        const top: u32 = @intCast(margin_top);
        const left: u32 = @intCast(self.margin.left);
        const body_v: layout.VerticalGeometry = .{ .y_64 = top * scale, .height_64 = @intCast(body_height_64) };
        body.* = body_v.toRect(left, self.width + self.padding.left + self.padding.right);
        body_precise.* = body_v.optional();
        const x = left + self.padding.left;
        const y = top + self.padding.top;
        for (boxes[0..result.boxes_written], blocks) |*box, block| {
            var vertical = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
            if (@as(u64, vertical.y_64) + y * scale + vertical.height_64 > layout.max_document_height * scale)
                return error.UnsupportedBodyGeometry;
            vertical.y_64 += y * scale;
            box.precise = vertical.optional();
            if (box.horizontal) |*h| h.x_px64 += x * scale;
            box.rect = vertical.toRect(box.rect.x + x, box.rect.width);
            const visible = layout.clipVertical(box.rect, box.precise, opt.height, opt.scroll_y);
            box.visible = if (visible) |clip| clip.rect else null;
            box.visible_precise = if (visible) |clip| clip.precise else null;
            box.actionable = block.kind != .text and !block.disabled and visible != null and box.continuations == null;
        }
        for (lines[0..result.lines_written]) |*line| {
            line.rect.x += x;
            line.rect.y += y;
            if (line.font) |*font| {
                font.x_64 += x * scale;
                font.top_64 += y * scale;
                font.baseline_64 += @as(i64, y) * scale;
            }
        }
        var scroll_end: i64 = flow_height_64;
        if (result.visible_child_overflow_end_64) |end| {
            const shifted = @as(i64, end) + @as(i64, y) * scale;
            if (shifted > layout.max_document_height * scale) return error.UnsupportedBodyGeometry;
            result.visible_child_overflow_end_64 = @intCast(shifted);
            scroll_end = @max(scroll_end, shifted);
        }
        result.document_height = layout.ceilPx(@intCast(scroll_end));
        result.document_height_64 = if (@mod(scroll_end, scale) != 0) @intCast(scroll_end) else null;
        return result;
    }

    /// Compute the source-position hypothetical normal-flow box using the
    /// same collapsed-margin layout. This detached probe never displaces
    /// the actual document. Nested contexts and alternative alignments
    /// need more than a flat normal-flow prefix.
    fn staticRootPosition(self: BodyFlow, blocks: []const layout.Block, placements: []const positioned.Placement, index: usize, opt: layout.Options) !layout.Rect {
        const candidate = blocks[index];
        const ratio_cursor = candidate.aspect_ratio != null and placements[index].position == .absolute and
            !candidate.rtl_containing and !candidate.flow_root and candidate.flex_overflow == .visible and
            (candidate.content_width != null or candidate.content_height != null or candidate.relative_width != null or candidate.relative_height != null);
        if (self.fixed_height != null or placements[index].parent != null or
            candidate.text.len != 0 or candidate.kind != .text or candidate.flex_item or
            candidate.flex_row != null or candidate.grid_template != null or
            (!ratio_cursor and (candidate.content_width == null or candidate.content_height == null or
                candidate.content_height.? == 0 or candidate.relative_width != null or
                candidate.relative_height != null or candidate.min_width != null or candidate.max_width != null or
                candidate.min_height != null or candidate.max_height != null)) or candidate.intrinsic_width != null or
            !std.meta.eql(candidate.margin, layout.Margins{}) or
            !std.meta.eql(candidate.auto_margin, layout.AutoMargins{}))
            return error.UnsupportedPositionStaticInset;
        // Do not infer a hypothetical containing box from an in-flow prefix
        // whose geometry depends on later children or discontinuous owners.
        for (blocks[0..index], placements[0..index]) |block, placement| {
            if (placement.position != .static or block.flow_parent != null or
                block.flex_item or block.flex_row != null or block.grid_template != null or
                block.margin.top < 0 or block.margin.bottom < 0)
                return error.UnsupportedPositionStaticInset;
        }
        var probe_boxes: [layout.max_blocks]layout.Box = undefined;
        var probe_lines: [max_lines]layout.Line = undefined;
        var probe_body: ?layout.Rect = null;
        var probe_vertical: ?layout.VerticalGeometry = null;
        if (ratio_cursor) {
            // Only the top and left of this flat LTR zero-margin hypothesis
            // are consumed. Measure its normal-flow origin before solving
            // the independent absolute box. A definite positive block
            // cursor prevents the hypothetical box from collapsing through
            // itself; it participates in no render or following flow.
            var probe: [layout.max_blocks]layout.Block = undefined;
            @memcpy(probe[0..index], blocks[0..index]);
            probe[index] = .{ .id = candidate.id, .text = "", .content_width = 0, .content_height = 1, .padding = .{} };
            _ = try self.apply(probe[0 .. index + 1], opt, &probe_boxes, &probe_lines, &probe_body, &probe_vertical);
        } else {
            _ = try self.apply(blocks[0 .. index + 1], opt, &probe_boxes, &probe_lines, &probe_body, &probe_vertical);
        }
        const hypothetical = probe_boxes[index];
        if (hypothetical.precise != null) return error.UnsupportedPositionStaticInset;
        return hypothetical.rect;
    }

    fn stickyContentBand(block: layout.Block, box: layout.Box, padding: bool) sticky.Interval {
        const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
        const edges = block.border_edges orelse positioned.uniformInsets(block.border_width);
        const pads = if (padding) layout.Insets{} else block.padding orelse layout.Insets{};
        return .{ .start = @as(i64, v.y_64) + (edges.top + pads.top) * layout.subpixels_per_px, .end = @as(i64, v.y_64) + v.height_64 - (edges.bottom + pads.bottom) * layout.subpixels_per_px };
    }

    fn stickyDisplacement(self: BodyFlow, index: usize, blocks: []const layout.Block, placements: []const positioned.Placement, boxes: []const layout.Box, opt: layout.Options, body_v: layout.VerticalGeometry, result: layout.Result, plain_root_programmatic: bool) !i64 {
        const p = placements[index];
        const block = blocks[index];
        if (!self.viewport_overflow_visible or !isAutoPositionInset(p.left) or !isAutoPositionInset(p.right) or
            !std.meta.eql(block.margin, layout.Margins{}) or !std.meta.eql(block.auto_margin, layout.AutoMargins{}) or
            p.sticky_port != .visible) return error.UnsupportedStickyScope;
        const unit = layout.subpixels_per_px;
        const flow_end = result.document_height_64 orelse result.document_height * unit;
        if (plain_root_programmatic) {
            // This flag is admitted only for the scoped programmatic
            // fixture's normal/contained-sticky flow. Legacy wheel, sticky
            // snapshots and fixed archives retain their original guards.
            const axis = try layout.root_scroll_axis.pinnedDpr1(flow_end, opt.height);
            if (opt.scroll_y > axis.max_scroll_y) return error.UnsupportedStickyScrollOffset;
        } else if (opt.scroll_y * unit > flow_end -| (opt.height * unit)) return error.UnsupportedStickyScrollOffset;
        const containing = if (block.flow_parent) |parent| stickyContentBand(blocks[parent], boxes[parent], false) else sticky.Interval{ .start = @as(i64, body_v.y_64) + self.padding.top * unit, .end = @as(i64, body_v.y_64) + body_v.height_64 - self.padding.bottom * unit };
        var port: sticky.Interval = .{ .start = @as(i64, opt.scroll_y) * unit, .end = (@as(i64, opt.scroll_y) + opt.height) * unit };
        var ancestor = block.flow_parent;
        while (ancestor) |i| : (ancestor = blocks[i].flow_parent) switch (placements[i].sticky_port) {
            .visible, .clip => {},
            .hidden => {
                // Inner programmatic scroll is never restored or dispatched
                // here: the hidden scrollport retains its zero offset.
                // Pinned Chromium contracts the clipping rectangle by
                // scroll container padding before applying sticky insets.
                port = stickyContentBand(blocks[i], boxes[i], false);
                break;
            },
            .unproved => return error.UnsupportedStickyScrollport,
        };
        const height_64 = port.end - port.start;
        if (height_64 <= 0 or @mod(height_64, unit) != 0) return error.UnsupportedStickyGeometry;
        const before = try positioned.used(p.top, @intCast(@divExact(height_64, unit)));
        const after = try positioned.used(p.bottom, @intCast(@divExact(height_64, unit)));
        const v = boxes[index].precise orelse layout.VerticalGeometry.fromRect(boxes[index].rect);
        const shift = try sticky.displacement(.{ .start = v.y_64, .end = @as(i64, v.y_64) + v.height_64 }, containing, port, if (before) |value| value * unit else null, if (after) |value| value * unit else null);
        if (@mod(shift, unit) != 0) return error.UnsupportedStickyGeometry;
        return @divExact(shift, unit);
    }

    fn applyPositioned(self: BodyFlow, blocks: []const layout.Block, placements: []const positioned.Placement, sticky_flex_owners: []const ?usize, opt: layout.Options, boxes: []layout.Box, lines: []layout.Line, body: *?layout.Rect, body_precise: *?layout.VerticalGeometry, plain_root_programmatic: bool) !layout.Result {
        if (blocks.len != placements.len or blocks.len != sticky_flex_owners.len or boxes.len < blocks.len) return error.UnsupportedPositionScope;
        var normal_blocks: [layout.max_blocks]layout.Block = undefined;
        var normal_boxes: [layout.max_blocks]layout.Box = undefined;
        var normal_indices: [layout.max_blocks]usize = undefined;
        var flow_indices: [layout.max_blocks]?usize = @splat(null);
        var count: usize = 0;
        var any_positioned = false;
        for (blocks, placements, 0..) |block, placement, index| {
            if (placement.position != .static) any_positioned = true;
            if (placement.position.outOfFlow()) continue;
            normal_blocks[count] = block;
            if (block.flow_parent) |parent| {
                if (parent >= index) return error.UnsupportedPositionScope;
                normal_blocks[count].flow_parent = flow_indices[parent] orelse return error.UnsupportedPositionScope;
            }
            if (block.admitted_flex_owner) |parent|
                normal_blocks[count].admitted_flex_owner = flow_indices[parent] orelse return error.UnsupportedPositionScope;
            normal_indices[count] = index;
            flow_indices[index] = count;
            count += 1;
        }
        if (!any_positioned) return self.apply(blocks, opt, boxes, lines, body, body_precise);
        // Navigation and text selection are not claimed across overlapping layers.
        for (blocks, placements) |block, placement|
            if (block.kind != .text and (!block.clipped_control_label or placement.position != .absolute))
                return error.UnsupportedPositionActions;
        var result = try self.apply(normal_blocks[0..count], opt, normal_boxes[0..count], lines, body, body_precise);
        for (normal_boxes[0..count], normal_indices[0..count]) |box, original| boxes[original] = box;
        const unit = layout.subpixels_per_px;
        const Offset = struct { x: i64 = 0, y: i64 = 0 };
        var shifts: [layout.max_blocks]Offset = @splat(.{});
        var definite_content_heights: [layout.max_blocks]?u32 = @splat(null);
        for (placements, blocks, 0..) |placement, block, index| switch (placement.position) {
            .static, .relative, .sticky => {
                // Flex-row ownership does not change in-flow block containment.
                const position_owner = sticky_flex_owners[index] orelse block.flow_parent;
                const ancestor: Offset = if (position_owner) |parent| shifts[parent] else .{};
                var offset = ancestor;
                const basis_height = if (block.flow_parent) |parent| definite_content_heights[parent] else self.fixed_height;
                if (block.content_height != null or block.relative_height != null) {
                    const padding = block.padding orelse positioned.uniformInsets(opt.padding);
                    const border = block.border_edges orelse positioned.uniformInsets(block.border_width);
                    const inset = padding.top + padding.bottom + border.top + border.bottom;
                    const preferred: layout.Width = if (block.content_height) |px| .{ .px = px } else .{ .percent = block.relative_height.? };
                    const bounds = try layout.HeightBounds.resolve(block.min_height, block.max_height, basis_height, block.box_sizing, inset);
                    definite_content_heights[index] = bounds.definite(try layout.resolveHeightBound(preferred, basis_height, block.box_sizing, inset));
                }
                if (placement.position == .relative) {
                    var basis_width = self.width;
                    if (block.flow_parent) |parent| {
                        const owner = blocks[parent];
                        const pads = owner.padding orelse positioned.uniformInsets(opt.padding);
                        const edges = owner.border_edges orelse positioned.uniformInsets(owner.border_width);
                        const inset_x = pads.left + pads.right + edges.left + edges.right;
                        basis_width = boxes[parent].rect.width -| inset_x;
                    }
                    const l = try positioned.used(placement.left, basis_width);
                    const r = try positioned.used(placement.right, basis_width);
                    const t = try positioned.used(placement.top, basis_height);
                    const b = try positioned.used(placement.bottom, basis_height);
                    offset.x += positioned.delta(l, r);
                    offset.y += positioned.delta(t, b);
                }
                if (placement.position == .sticky) {
                    const rect = body.* orelse return error.UnsupportedStickyGeometry;
                    offset.y += try self.stickyDisplacement(index, blocks, placements, boxes, opt, body_precise.* orelse layout.VerticalGeometry.fromRect(rect), result, plain_root_programmatic);
                }
                shifts[index] = offset;
                if (offset.x != 0 or offset.y != 0)
                    try positioned.shift(&boxes[index], lines, offset.x, offset.y, opt);
            },
            .absolute, .fixed => {
                const fixed = placement.position == .fixed;
                if (fixed) {
                    const unit64 = layout.subpixels_per_px;
                    const flow_end = result.document_height_64 orelse result.document_height * unit64;
                    const inside = if (plain_root_programmatic)
                        opt.scroll_y <= (try layout.root_scroll_axis.pinnedDpr1(flow_end, opt.height)).max_scroll_y
                    else
                        opt.scroll_y * unit64 <= flow_end -| (opt.height * unit64);
                    if (!self.viewport_overflow_visible or placement.parent != null or block.flow_parent != null or !inside)
                        return error.UnsupportedFixedScope;
                }
                var containing: layout.Rect = .{ .x = 0, .y = 0, .width = opt.width, .height = opt.height };
                if (fixed) containing.y = opt.scroll_y;
                if (placement.parent) |parent| {
                    if (parent >= index or placements[parent].level != null or
                        (placements[parent].position != .relative and placements[parent].position != .absolute))
                        return error.UnsupportedPositionContainingBlock;
                    const border = blocks[parent].border_edges orelse layout.Insets{
                        .top = blocks[parent].border_width,
                        .right = blocks[parent].border_width,
                        .bottom = blocks[parent].border_width,
                        .left = blocks[parent].border_width,
                    };
                    const rect = boxes[parent].rect;
                    if (boxes[parent].precise != null or rect.width < border.left + border.right or rect.height < border.top + border.bottom)
                        return error.UnsupportedPositionContainingBlock;
                    containing = .{ .x = rect.x + border.left, .y = rect.y + border.top, .width = rect.width - border.left - border.right, .height = rect.height - border.top - border.bottom };
                }
                var l = try positioned.used(placement.left, containing.width);
                const r = try positioned.used(placement.right, containing.width);
                var t = try positioned.used(placement.top, containing.height);
                const b = try positioned.used(placement.bottom, containing.height);
                const margin = try placement.absoluteMargins(containing.width);
                if (placement.inline_static_block_start) {
                    const parent = placement.parent orelse return error.UnsupportedPositionStaticInset;
                    if (fixed or placement.position != .absolute or t != null or b != null or l == null or r != null or
                        margin.top < 0 or margin.bottom < 0 or blocks[parent].text.len != 0 or
                        blocks[parent].flex_row != null or blocks[parent].grid_template != null)
                        return error.UnsupportedPositionStaticInset;
                    for (blocks[parent + 1 .. index]) |prior| if (prior.flow_parent == parent)
                        return error.UnsupportedPositionStaticInset;
                    const pads = blocks[parent].padding orelse positioned.uniformInsets(opt.padding);
                    t = pads.top;
                }
                if (placement.static_position_parent) |parent| {
                    if (parent >= index or !std.meta.eql(margin, layout.Margins{}))
                        return error.UnsupportedPositionStaticInset;
                    const owner = blocks[parent];
                    const parent_box = boxes[parent];
                    if (parent_box.precise != null or parent_box.horizontal != null or owner.text.len != 0 or
                        owner.flex_row != null or owner.grid_template != null or owner.columns != null or owner.flex_item)
                        return error.UnsupportedPositionStaticInset;
                    // The first in-flow child would begin at this content
                    // edge. Real preceding flow needs the sibling cursor;
                    // never guess it from the containing block's border.
                    for (blocks[parent + 1 .. index]) |prior| {
                        if (prior.flow_parent == parent) return error.UnsupportedPositionStaticInset;
                    }
                    const pads = owner.padding orelse positioned.uniformInsets(opt.padding);
                    const borders = owner.border_edges orelse positioned.uniformInsets(owner.border_width);
                    if (l == null and r == null)
                        l = @as(i64, parent_box.rect.x) + borders.left + pads.left - containing.x;
                    if (t == null and b == null)
                        t = @as(i64, parent_box.rect.y) + borders.top + pads.top - containing.y;
                }
                if (placement.parent == null and ((l == null and r == null) or (t == null and b == null))) {
                    if (fixed) return error.UnsupportedFixedStaticInset;
                    if (!std.meta.eql(margin, layout.Margins{})) return error.UnsupportedPositionStaticInset;
                    const hypothetical = try self.staticRootPosition(blocks, placements, index, opt);
                    if (l == null and r == null) l = hypothetical.x;
                    if (t == null and b == null) t = hypothetical.y;
                }
                if ((l == null and r == null) or (t == null and b == null)) {
                    // The unsupported general case needs a real in-flow
                    // predecessor cursor. An empty, explicit-height positioned
                    // block has no prior line or in-flow nested block admitted
                    // by intake. Its static block-start is its content edge.
                    const parent = placement.parent orelse return error.UnsupportedPositionStaticInset;
                    const owner = blocks[parent];
                    const padding = owner.padding orelse positioned.uniformInsets(opt.padding);
                    if (l == null and r == null) l = padding.left;
                    if (t == null and b == null) {
                        if (owner.text.len != 0 or owner.flex_row != null or owner.flex_item or
                            margin.top != 0 or margin.bottom != 0)
                            return error.UnsupportedPositionStaticInset;
                        for (blocks[parent + 1 .. index]) |prior| {
                            if (prior.flow_parent == parent) return error.UnsupportedPositionStaticInset;
                        }
                        t = padding.top;
                    }
                }
                const auto_x = isAutoPositionInset(placement.left) or isAutoPositionInset(placement.right);
                const auto_y = isAutoPositionInset(placement.top) or isAutoPositionInset(placement.bottom);
                const spec = try positioned.sizeAbsolute(block, opt.padding, containing, .{ .before = l, .after = r }, .{ .before = t, .after = b }, auto_x, auto_y, margin);
                var local = opt;
                local.width = containing.width;
                local.containing_height = containing.height;
                local.outer = 0;
                local.gap = 0;
                local.scroll_y = 0;
                local.margin_collapse = null;
                const line_start = result.lines_written;
                var detached: [1]layout.Box = undefined;
                const got = try layout.layout(&.{spec}, local, &detached, lines[line_start..]);
                var box = detached[0];
                box.first_line += line_start;
                const x = try positioned.axisOrigin(.{ .before = l, .after = r }, containing.width, box.rect.width, margin.left, margin.right, placement.auto_left, placement.auto_right, auto_x, .horizontal);
                const y = try positioned.axisOrigin(.{ .before = t, .after = b }, containing.height, box.rect.height, margin.top, margin.bottom, placement.auto_top, placement.auto_bottom, auto_y, .vertical);
                try positioned.shift(&box, lines, @as(i64, containing.x) + x, @as(i64, containing.y) + y, opt);
                if (block.clipped_control_label) {
                    // Only the proved single leaf can regain the action
                    // from the shifted border box. It may not escape its
                    // containing block or depend on partial viewport hits.
                    if (box.line_count != 0 or block.disabled or
                        !containmentRect(containing, box.rect) or
                        !containmentRect(.{ .x = 0, .y = opt.scroll_y, .width = opt.width, .height = opt.height }, box.rect))
                        return error.UnsupportedPositionActions;
                    box.actionable = true;
                }
                result.lines_written += got.lines_written;
                boxes[index] = box;
            },
        };
        const has_sticky = for (placements) |p| {
            if (p.position == .sticky) break true;
        } else false;
        // No inner clipping renderer is claimed. Hidden and clip boxes
        // used for sticky comparisons must contain the entire visible ink
        // of this text-free descendant subtree, both before and after shift.
        if (has_sticky) for (blocks, placements, 0..) |_, p, i| {
            var ancestor = blocks[i].flow_parent;
            while (ancestor) |j| : (ancestor = blocks[j].flow_parent) {
                if (placements[j].sticky_port != .clip and placements[j].sticky_port != .hidden) continue;
                // Existing positioned profiles still reject these ancestors.
                const port = stickyContentBand(blocks[j], boxes[j], true);
                const v = boxes[i].precise orelse layout.VerticalGeometry.fromRect(boxes[i].rect);
                const x = boxes[j].horizontal;
                const edges = blocks[j].border_edges orelse positioned.uniformInsets(blocks[j].border_width);
                if (p.position.outOfFlow() or v.y_64 < port.start or @as(i64, v.y_64) + v.height_64 > port.end or
                    x != null or boxes[i].horizontal != null or
                    boxes[i].rect.x < boxes[j].rect.x + edges.left or
                    boxes[i].rect.x + boxes[i].rect.width > boxes[j].rect.x + boxes[j].rect.width - edges.right or
                    blocks[i].text.len != 0) return error.UnsupportedStickyClipping;
            }
        };
        result.boxes_written = blocks.len;
        // Body box itself remains in-flow; only scroll extent can grow.
        for (boxes[0..blocks.len], placements, shifts[0..blocks.len]) |box, placement, offset| if (placement.position != .fixed and (placement.position != .static or offset.y != 0)) {
            const vertical = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
            const end = vertical.y_64 + vertical.height_64;
            const used = result.document_height_64 orelse result.document_height * unit;
            if (end > used) {
                result.document_height = layout.ceilPx(end);
                result.document_height_64 = if (end % unit != 0) end else null;
            }
        };
        return result;
    }
};

fn planBodyCouldPaint(style: cascade.Style) bool {
    return style.width != null or style.height != null or style.min_width != null or style.max_width != null or
        style.min_height != null or style.max_height != null or style.hasColumns() or
        (style.position orelse .static) != .static or
        (style.display != null and style.display != .block);
}

fn stickyViewportVisible(style: cascade.Style) bool {
    return (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible;
}

fn standardsRootBackground(style: cascade.Style) !?cascade.Color {
    if (hasBackgroundImage(style)) return error.UnsupportedBackgroundSvgScope;
    if (hasTranslation(style)) return error.UnsupportedTranslationScope;
    if ((style.position orelse .static) != .static) return error.UnsupportedPositionContainingBlock;
    if ((style.opacity orelse 1) != 1) return error.UnsupportedOpacityGroup;
    var without_background = style;
    without_background.background_color = null;
    // In this scope the root layout box is unadorned and auto-sized.
    // Explicit zero resets and box sizing alone do not change its geometry.
    if (cascade.MarginLength.isZero(without_background.margin_top)) without_background.margin_top = null;
    if (cascade.MarginLength.isZero(without_background.margin_right)) without_background.margin_right = null;
    if (cascade.MarginLength.isZero(without_background.margin_bottom)) without_background.margin_bottom = null;
    if (cascade.MarginLength.isZero(without_background.margin_left)) without_background.margin_left = null;
    if (paddingPixels(without_background.padding_top) == 0) without_background.padding_top = null;
    if (paddingPixels(without_background.padding_right) == 0) without_background.padding_right = null;
    if (paddingPixels(without_background.padding_bottom) == 0) without_background.padding_bottom = null;
    if (paddingPixels(without_background.padding_left) == 0) without_background.padding_left = null;
    if (without_background.border_width == 0) {
        without_background.border_width = null;
        without_background.border_color = null;
    }
    without_background.box_sizing = null;
    if (hasBoxStyle(without_background) or (style.display != null and style.display != .block and style.display != .none))
        return error.UnsupportedBodyGeometryRoot;
    if (style.background_color) |bg| {
        if (bg.a == 0) return null;
        if (bg.a != 255) return error.UnsupportedAlphaColor;
    }
    return style.background_color;
}

fn requireTextMetrics(computed: cascade.Computed, opt: layout.Options) !void {
    if ((computed.style.letter_spacing orelse 0) != 0) return error.UnsupportedLetterSpacingScope;
    // A parsed family list is not a font resolver. Do not silently raster with
    // the legacy fixed glyph font when an authored family can affect a line.
    if (computed.style.font_family != null) return error.UnsupportedFontFamilyMetrics;
    if ((computed.style.font_weight orelse 400) != 400) return error.UnsupportedFontWeightMetrics;
    if (computed.style.text_align) |alignment| if (alignment != .start and alignment != .left) return error.UnsupportedTextAlignment;
    if ((computed.style.text_align_last orelse .auto) != .auto) return error.UnsupportedTextAlignment;
    if (computed.style.direction == .rtl) return error.UnsupportedTextDirection;
    if (computed.style.line_height) |value| {
        const used = value.used(computed.font_px) catch return error.UnsupportedLineHeightMetrics;
        // 'normal' uses this renderer's existing font-dependent default.
        // An explicit used px value must be represented by the line grid.
        if (used == .px and used.px != @as(f64, @floatFromInt(opt.line_height))) return error.UnsupportedLineHeightMetrics;
    }
}

fn weightFor(computed: cascade.Computed) f64 {
    return computed.style.font_weight orelse 400;
}

fn usedFontFeatures(computed: cascade.Computed) cascade.FontFeatures {
    return (computed.style.font_feature_settings orelse cascade.FontFeatures{}).withTabular(computed.style.font_variant_numeric == .tabular);
}

fn compatibleTextRun(owner: cascade.Computed, descendant: cascade.Computed) !void {
    if (owner.font_px != descendant.font_px or
        (owner.style.letter_spacing orelse 0) != (descendant.style.letter_spacing orelse 0) or
        !std.meta.eql(owner.style.font_family, descendant.style.font_family) or
        (owner.style.font_variant_ligatures orelse .normal) != (descendant.style.font_variant_ligatures orelse .normal) or
        !std.meta.eql(usedFontFeatures(owner), usedFontFeatures(descendant)) or
        !std.meta.eql(owner.style.line_height, descendant.style.line_height))
        return error.UnsupportedMixedFontRun;
}

fn resolveTrustedMetrics(provider: TextMetricsProvider, computed: cascade.Computed, text: []const u8, allow_breaks: bool, allow_ahem: bool) !layout.TextMetrics {
    return resolveTrustedMetricsWithPunctuation(provider, computed, text, allow_breaks, allow_ahem, false);
}

fn directPunctuationScalar(cp: u21) bool {
    return cascade.directPunctuation(cp) != null;
}

fn resolveTrustedMetricsWithPunctuation(provider: TextMetricsProvider, computed: cascade.Computed, text: []const u8, allow_breaks: bool, allow_ahem: bool, allow_punctuation: bool) !layout.TextMetrics {
    if ((computed.style.letter_spacing orelse 0) != 0) return error.UnsupportedLetterSpacingScope;
    // Optional-feature suppression must enter a verified shaping callback
    // on multi-character runs, rather than be ignored by advance-only text.
    if (!usedFontFeatures(computed).isNormal())
        return error.UnsupportedFontFeatureScope;
    if (computed.style.font_variant_ligatures == .none and text.len > 1)
        return error.UnsupportedFontLigatureScope;
    if (text.len == 0) return error.UnsupportedTrustedTypographyScope;
    const rtl = computed.style.direction == .rtl;
    if (rtl) {
        if (computed.style.text_align == .justify or computed.style.text_align_last == .justify)
            return error.UnsupportedTextDirection;
        // Each mandatory-break segment is one strong L run. Spaces
        // resolve with adjacent L letters; no mirroring, weak numeric
        // runs, Arabic shaping, directional marks, or isolates are guessed.
        for (text) |byte|
            if (!std.ascii.isAlphabetic(byte) and byte != ' ' and !(allow_breaks and byte == '\n'))
                return error.UnsupportedTextDirection;
    }
    var has_latin = false;
    var contains_break = false;
    for (text) |byte| {
        if (byte == '\n' and allow_breaks) {
            contains_break = true;
            continue;
        }
        if (byte < ' ' or byte == 0x7f) return error.UnsupportedText;
        has_latin = has_latin or byte >= 0x80;
    }
    // A forced break is a layout boundary, not a glyph. The current
    // provider attests direct glyph mapping with no inter-glyph shaping.
    var glyph_bytes: [layout.max_text_bytes]u8 = undefined;
    const run = if (contains_break) run: {
        if (text.len > glyph_bytes.len) return error.InputLimit;
        var n: usize = 0;
        for (text) |byte| if (byte != '\n') {
            glyph_bytes[n] = byte;
            n += 1;
        };
        break :run glyph_bytes[0..n];
    } else text;
    var metrics = provider.resolve(provider.ctx, .{
        .family = computed.style.font_family,
        .font_px = computed.font_px,
        .weight = weightFor(computed),
        .text = run,
        .allow_latin = has_latin,
        .punctuation = if (allow_punctuation) directPunctuationScalar else null,
        .allow_punctuation_fallback = if (computed.style.line_height) |height|
            allow_punctuation and height != .normal
        else
            false,
        .allow_ahem = allow_ahem,
        .ligatures = computed.style.font_variant_ligatures orelse .normal,
        .features = usedFontFeatures(computed),
    }) orelse return if (has_latin) error.UnsupportedText else error.UnsupportedFontFamilyMetrics;
    if (contains_break) {
        if (metrics.unicode_count > metrics.unicode.len) return error.UnsupportedText;
        var offset: usize = 0;
        var glyph_offset: usize = 0;
        for (metrics.unicode[0..metrics.unicode_count]) |*glyph| {
            const target = glyph.byte_start;
            while (offset < text.len and (glyph_offset < target or text[offset] == '\n')) : (offset += 1) {
                if (text[offset] != '\n') glyph_offset += 1;
            }
            if (offset == text.len or glyph_offset != target) return error.UnsupportedText;
            glyph.byte_start = @intCast(offset);
        }
    }
    return metricsWithLineHeight(computed, metrics);
}

fn metricsWithLineHeight(computed: cascade.Computed, metrics: FaceMetrics) !layout.TextMetrics {
    const rtl = computed.style.direction == .rtl;
    const scale = layout.subpixels_per_px;
    const authored_height_px: ?f64 = if (computed.style.line_height) |value| switch (value) {
        .normal => null,
        .px => |px| px,
        // The computed unitless multiplier inherits unchanged. At layout,
        // its element-font basis is the browser's quantized CSS size.
        .number => |factor| @floor(computed.font_px * scale) * factor / scale,
    } else null;
    const height_64 = if (authored_height_px) |px| height: {
        const units = @floor(px * scale);
        if (!std.math.isFinite(units) or units < 1 or units > layout.max_metric * scale)
            return error.UnsupportedLineHeightMetrics;
        break :height @as(u32, @intFromFloat(units));
    } else height: {
        if (metrics.normal_line_height == 0 or metrics.normal_line_height > layout.max_metric) return error.UnsupportedLineHeightMetrics;
        break :height metrics.normal_line_height * scale;
    };
    return .{
        .face = metrics,
        .font_px = computed.font_px,
        .line_height = layout.ceilPx(height_64),
        .line_height_64 = height_64,
        .alignment = switch (computed.style.text_align orelse .start) {
            .start => if (rtl) .right else .left,
            .left => .left,
            .center => .center,
            .end => if (rtl) .left else .right,
            .right => .right,
            .justify => .justify,
        },
        .alignment_last = switch (computed.style.text_align_last orelse .auto) {
            .auto => null,
            .start => if (rtl) .right else .left,
            .left => .left,
            .center => .center,
            .end => if (rtl) .left else .right,
            .right => .right,
            .justify => .justify,
        },
    };
}

/// CSS UI compatibility values still participate in the canonical
/// cascade. This narrow compositor accepts an actual button only when
/// author paint disables the native skin and its declared block display
/// cannot be changed by the native appearance adjustment. The existing
/// button's action, disabled state, sizing and layout remain authoritative.
fn ordinaryExplicitButton(attrs: []const cascade.Attribute) bool {
    var explicit_type = false;
    for (attrs) |attr| {
        if (dom.eq(attr.name, "type")) {
            if (explicit_type or !dom.eq(attr.value, "button")) return false;
            explicit_type = true;
        } else if (!isAny(attr.name, &.{ "id", "class", "aria-label", "disabled" })) return false;
    }
    return explicit_type;
}

/// Stock Chromium reports the specified appearance but suppresses
/// native drawing for this independently styled, enabled button. This
/// receipt is paint-only: placement, label clipping, resources and input
/// behavior must still pass their own validation.
fn stockAuthorButtonSurface(style: cascade.Style, attrs: []const cascade.Attribute) bool {
    if (style.appearance != .auto or !ordinaryExplicitButton(attrs) or
        (style.display != null and style.display != .block and style.display != .inline_block) or
        (style.box_sizing orelse .border_box) != .border_box or style.width == null or style.width.? != .px or style.width.?.px == 0 or
        fixedHeight(style.height) == null or fixedHeight(style.height).? == 0 or
        style.background_color == null or style.background_color.?.a != 0 or
        style.hasCornerPaint() or style.box_shadow != null or hasTranslation(style) or
        (style.opacity orelse 1) != 1 or style.outline_style != null or
        paddingPixels(style.padding_top) == null or paddingPixels(style.padding_right) == null or
        paddingPixels(style.padding_bottom) == null or paddingPixels(style.padding_left) == null)
        return false;
    const borders = style.borders orelse return false;
    if (borders.style_explicit_mask != 0b1111) return false;
    const first = borders.edges[0];
    if (first.style != .solid) return false;
    for (borders.edges[1..]) |edge| if (!std.meta.eql(first, edge)) return false;
    return first.width != 0 and (first.color == .transparent or (first.color == .rgb and first.color.rgb.a == 0));
}

fn authorButtonPaintProven(style: cascade.Style, tag: []const u8, fixed: bool) bool {
    if (style.appearance == null or style.display == .none) return true;
    if (!fixed or !dom.eq(tag, "button") or style.display != .block or
        style.background_color == null or style.width == null or style.width.? != .px or fixedHeight(style.height) == null)
        return false;
    const edges = style.borders orelse return false;
    if (edges.style_explicit_mask != 0b1111) return false;
    // Independent nonuniform border-corner joins are not yet exact for
    // these controls. This admission does not change the painter.
    const top = edges.edges[0];
    if (top.style != .none and top.style != .solid) return false;
    for (edges.edges[1..]) |edge| if (!std.meta.eql(edge, top)) return false;
    return true;
}

/// Initial selectedness for a closed, one-line HTML select with direct
/// option children. Keep the last explicit `selected`; otherwise the
/// first eligible (not disabled) option wins. User changes are not modeled.
fn closedSelectLabel(doc: dom.Document, indexes: []const NodeInfo, index: usize) !struct { raw: []const u8, option: usize } {
    for (indexes[index].element.?.attributes) |attr| {
        if (isAny(attr.name, &.{ "multiple", "contenteditable", "is" })) return error.UnsupportedClosedSelectOptions;
        if (dom.eq(attr.name, "size") and !std.mem.eql(u8, attr.value, "1")) return error.UnsupportedClosedSelectOptions;
        if (dom.eq(attr.name, "dir") and !dom.eq(attr.value, "ltr")) return error.UnsupportedClosedSelectOptions;
    }
    var first_eligible: ?usize = null;
    var last_explicit: ?usize = null;
    var count: usize = 0;
    for (doc.nodes[index + 1 ..], index + 1..) |node, i| {
        if (!isDescendant(doc, i, index)) break;
        if (node.parent.? == index) {
            if (node.kind == .text and dom.trim(node.value).len == 0) continue;
            if (node.kind != .element or !dom.eq(node.value, "option")) return error.UnsupportedClosedSelectOptions;
            count += 1;
            if (count > 512) return error.UnsupportedClosedSelectOptions;
            var disabled = false;
            for (indexes[i].element.?.attributes) |attr| {
                if (dom.eq(attr.name, "selected")) last_explicit = i;
                if (dom.eq(attr.name, "disabled")) disabled = true;
                if (isAny(attr.name, &.{ "style", "dir", "contenteditable", "is" })) return error.UnsupportedClosedSelectOptions;
            }
            if (first_eligible == null and !disabled) first_eligible = i;
        } else if (node.kind != .text or doc.nodes[node.parent.?].parent.? != index or !dom.eq(doc.nodes[node.parent.?].value, "option")) {
            return error.UnsupportedClosedSelectOptions;
        }
    }
    const chosen = last_explicit orelse first_eligible orelse return error.UnsupportedClosedSelectOptions;
    const raw = label: {
        for (indexes[chosen].element.?.attributes) |attr| {
            if (!dom.eq(attr.name, "label")) continue;
            // The generic text entity lexer does not implement attribute-
            // value ambiguity. Leave such labels to the complete tokenizer.
            if (attr.value.len == 0 or std.mem.indexOfScalar(u8, attr.value, '&') != null) return error.UnsupportedClosedSelectOptions;
            break :label attr.value;
        }
        if (chosen + 1 >= doc.nodes.len or doc.nodes[chosen + 1].parent != @as(u16, @intCast(chosen)) or
            doc.nodes[chosen + 1].kind != .text or (chosen + 2 < doc.nodes.len and doc.nodes[chosen + 2].parent == @as(u16, @intCast(chosen))))
            return error.UnsupportedClosedSelectOptions;
        break :label doc.nodes[chosen + 1].value;
    };
    if (raw.len > 512 or dom.trim(raw).len == 0) return error.UnsupportedClosedSelectOptions;
    return .{ .raw = raw, .option = chosen };
}

/// Bounded author-painted select principal box: no native popup or arrow.
/// Padding and borders explicitly replace UA defaults; the single line's
/// used block height fills the content box exactly (no guessed centering).
fn closedSelectPaintProven(computed: cascade.Computed, style: cascade.Style) bool {
    if (style.appearance != .none or style.display != .block or style.direction == .rtl or
        style.box_sizing == null or style.width == null or
        (style.width.? != .px and style.width.? != .percent) or
        style.color == null or style.background_color == null or style.min_height != null or style.max_height != null or
        (style.position orelse .static) != .static or (style.float orelse .none) != .none or (style.clear orelse .none) != .none or
        (style.opacity orelse 1) != 1 or hasTranslation(style) or style.hasColumns() or preferredAspectRatio(style) != null or
        (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
        (style.text_decoration_line orelse .none) != .none or (style.text_transform orelse .none) != .none or
        (style.text_align orelse .start) == .justify or style.vertical_align != null) return false;
    const borders = style.borders orelse return false;
    if (borders.style_explicit_mask != 0b1111) return false;
    for (borders.edges) |edge| if (edge.style != .none and edge.style != .solid) return false;
    const top = paddingPixels(style.padding_top) orelse return false;
    const bottom = paddingPixels(style.padding_bottom) orelse return false;
    if (paddingPixels(style.padding_left) == null or paddingPixels(style.padding_right) == null) return false;
    const used = (style.line_height orelse return false).used(computed.font_px) catch return false;
    if (used != .px or used.px <= 0 or @floor(used.px) != used.px) return false;
    if (style.height == null or style.height.? == .auto) return true;
    const height = fixedHeight(style.height) orelse return false;
    const edge = resolveBorderEdges(borders, style.color.?).widths();
    const ignored = if (style.box_sizing == .border_box) top + bottom + edge.top + edge.bottom else 0;
    return @as(f64, @floatFromInt(height)) == used.px + @as(f64, @floatFromInt(ignored));
}

fn initialFocusAbsent(prefs: Preferences, source: []const u8) bool {
    if (prefs.initial_focus != .fresh_scripts_off) return false;
    // Scan the original validated bytes, not the projected tree. HTML
    // attribute names cannot be escaped or entity-decoded to hide this
    // ASCII token. Hits in comments, values and inert fragments disable
    // the optimization rather than becoming unsafe absence witnesses.
    for ([_][]const u8{ "autofocus", "http-equiv", "<iframe", "<frame", "<fencedframe", "<portal", "<object", "<embed" }) |candidate|
        if (std.ascii.findIgnoreCase(source, candidate) != null) return false;
    return true;
}

/// Absolute zero-area clipping consumes paint and pointer geometry, not DOM
/// source identity. This proof is only the passive 1px pattern. The span
/// remains in all selector/attribute/text indexes; the snapshot does not
/// publish accessibility or keyboard geometry for that clipped box.
fn passiveEmptyClip(style: cascade.Style, tag: []const u8, fixed_stock: bool, archive_headings: bool) bool {
    const passive_tag = isAny(tag, &.{ "span", "div", "p" }) or
        (archive_headings and clipTag(style.clip_path) == .empty_border_box and isAny(tag, &.{ "h1", "h2", "h3", "h4", "h5", "h6" }));
    if (!fixed_stock or !passive_tag or style.position != .absolute or
        style.width == null or style.width.? != .px or style.width.?.px != 1 or
        fixedHeight(style.height) != 1 or style.overflow_x != .hidden or style.overflow_y != .hidden or
        style.white_space != .nowrap or style.hasCornerPaint() or hasTranslation(style) or
        !isAutoPositionInset(style.top) or !isAutoPositionInset(style.bottom) or
        !isAutoPositionInset(style.left) or !isAutoPositionInset(style.right) or
        style.min_width != null or style.max_width != null or style.min_height != null or style.max_height != null or
        hasPhysicalBorder(style)) return false;
    inline for (.{ style.margin_top, style.margin_right, style.margin_bottom, style.margin_left }) |margin| {
        if (margin == null or margin.? != .px or margin.?.px != -1) return false;
    }
    inline for (.{ style.padding_top, style.padding_right, style.padding_bottom, style.padding_left }) |pad| {
        if (paddingPixels(pad) != 0) return false;
    }
    return true;
}

const SvgAttributes = struct {
    doc: dom.Document,
    indexes: []const NodeInfo,
    sheet: ?*const cascade.Program,

    support_direct_fill: ?DirectSvgFill = null,

    fn read(ptr: *const anyopaque, i: usize) []const cascade.Attribute {
        const self: *const SvgAttributes = @ptrCast(@alignCast(ptr));
        return self.indexes[i].element.?.attributes;
    }

    fn known(ptr: *const anyopaque, i: usize, cloned_under_use: ?usize) bool {
        const self: *const SvgAttributes = @ptrCast(@alignCast(ptr));
        const sheet = self.sheet orelse return true;
        const el = self.indexes[i].element.?;
        var ancestors: [cascade.max_ancestors]cascade.Element = undefined;
        const original = self.parents(self.doc.nodes[i].parent, &ancestors) orelse return false;
        if (self.support_direct_fill) |direct| {
            if (cloned_under_use == null and self.doc.nodes[i].parent == direct.host and dom.eq(el.tag, "path"))
                return sheet.svgPrimitiveFillProof(el, original, true) != .unproven;
        }
        if (!sheet.canKeepSvgPrimitivePaint(el, original)) return false;
        if (cloned_under_use) |use_node| {
            // Cloned symbol is the sole child of use. Its path siblings
            // retain their complete original sequence. Rebind containing
            // ancestors to this live use occurrence rather than an absent
            // or substituted stylesheet-proof owner.
            var subject = el;
            var prefix: usize = 0;
            if (dom.eq(el.tag, "symbol")) {
                unlinkSymbolSibling(&subject);
            } else {
                const original_parent = self.doc.nodes[i].parent orelse return false;
                ancestors[0] = self.indexes[original_parent].element.?;
                if (!dom.eq(ancestors[0].tag, "symbol")) return false;
                unlinkSymbolSibling(&ancestors[0]);
                prefix = 1;
            }
            const suffix = self.parents(@intCast(use_node), ancestors[prefix..]) orelse return false;
            if (!sheet.canKeepSvgPrimitivePaint(subject, ancestors[0 .. prefix + suffix.len])) return false;
        }
        return true;
    }

    fn directPathFill(ptr: *const anyopaque, i: usize) anyerror!?svg_shapes.Paint {
        const self: *const SvgAttributes = @ptrCast(@alignCast(ptr));
        const direct = self.support_direct_fill orelse return error.UnprovenSvgPrimitiveStyle;
        const sheet = self.sheet orelse return error.UnprovenSvgPrimitiveStyle;
        const element = self.indexes[i].element orelse return error.UnprovenSvgPrimitiveStyle;
        if (self.doc.nodes[i].parent != direct.host or !dom.eq(element.tag, "path"))
            return error.UnprovenSvgPrimitiveStyle;
        var chain: [cascade.max_ancestors]cascade.Element = undefined;
        const ancestors = self.parents(self.doc.nodes[i].parent, &chain) orelse return error.UnprovenSvgPrimitiveStyle;
        switch (sheet.svgPrimitiveFillProof(element, ancestors, true)) {
            .unproven => return error.UnprovenSvgPrimitiveStyle,
            .unchanged => return null,
            .owned => {},
        }
        for (element.attributes) |attr| {
            if (isAny(attr.name, &.{"fill", "style"})) return error.UnprovenSvgPrimitiveStyle;
        }
        const resolved = try sheet.computeResolvedWithScratch(element, ancestors, null, direct.inherited, direct.allocator, direct.scratch);
        const ink = resolved.style.fill orelse return error.UnprovenSvgPrimitiveStyle;
        return switch (ink) {
            .none => .none,
            .current_color => .current_color,
            .rgb => |c| if (c.a == 255) .{ .rgb = c } else error.UnprovenSvgPrimitiveStyle,
        };
    }

    fn unlinkSymbolSibling(element: *cascade.Element) void {
        element.previous_element = null;
        element.next_element = null;
        element.first_child = true;
        element.last_child = true;
    }

    fn parents(self: *const SvgAttributes, begin: ?u16, dest: []cascade.Element) ?[]const cascade.Element {
        var count: usize = 0;
        var current = begin;
        while (current) |node| : (current = self.doc.nodes[node].parent) {
            if (count == dest.len) return null;
            dest[count] = self.indexes[node].element orelse return null;
            count += 1;
        }
        return dest[0..count];
    }
};

/// Outer SVG geometry presentation attributes have author origin but
/// specificity zero and precede author CSS. Integer length attributes are
/// a bounded fallback only when cascade proved no declaration won that
/// axis. Explicit/invalid-at-computed-value CSS auto is not absence.
fn svgIntegerGeometry(attrs: []const cascade.Attribute, name: []const u8) !?u32 {
    for (attrs) |attr| {
        if (!dom.eq(attr.name, name)) continue;
        const value = dom.trim(attr.value);
        const length = if (std.mem.endsWith(u8, value, "px")) value[0 .. value.len - 2] else value;
        if (length.len == 0 or length.len > 5) return error.UnsupportedSvgViewport;
        for (length) |digit| if (!std.ascii.isDigit(digit)) return error.UnsupportedSvgViewport;
        return std.fmt.parseUnsigned(u32, length, 10) catch error.UnsupportedSvgViewport;
    }
    return null;
}

fn soleInlineGraphicChild(doc: dom.Document, parent: usize, child_tag: []const u8) ?usize {
    var child: ?usize = null;
    var i = parent + 1;
    while (i < doc.nodes.len and isDescendant(doc, i, parent)) : (i += 1) {
        const part = doc.nodes[i];
        if (part.parent != @as(u16, @intCast(parent))) continue;
        if (part.kind == .text and dom.trim(part.value).len == 0) continue;
        if (part.kind != .element or !dom.eq(part.value, child_tag) or child != null) return null;
        child = i;
    }
    return child;
}

fn measureInlineSvgLine(metrics: layout.TextMetrics, width: u32, height: u32, valign: cascade.VerticalAlign) !InlineSvgLine {
    const unit = layout.subpixels_per_px;
    const offset: i64 = switch (valign) {
        .baseline => 0,
        .px => |n| @as(i64, n) * unit,
        .px64 => |n| n,
        else => return error.UnsupportedVerticalAlign,
    };
    const strut_height = metrics.advanceY();
    if (metrics.line_height_64 == null or width == 0 or width > 128 or height == 0 or height > 128 or
        @abs(offset) > 8 * unit) return error.UnsupportedInlineSvg;
    // Blink's stock integer baseline for zero-length text struts, off
    // the pixel-sized font metrics, but a full LayoutUnit line advance.
    const asc = @as(i64, @intCast((metrics.face.ascent_64 + unit / 2) / unit * unit));
    const d = @as(i64, @intCast((metrics.face.descent_64 + unit / 2) / unit * unit));
    const baseline = @divFloor(asc + @divFloor(@as(i64, strut_height) - asc - d, 2), unit) * unit;
    if (baseline < 0 or baseline > strut_height) return error.UnsupportedInlineSvg;
    const svg_height = height * unit;
    const svg_above = @as(i64, svg_height) + offset;
    const above = @max(baseline, svg_above);
    const below = @max(@as(i64, strut_height) - baseline, -offset);
    return .{ .width = width, .svg_height_64 = svg_height, .line_height_64 = @intCast(above + below), .offset_y_64 = @intCast(above - svg_above) };
}

fn attachSvgPicture(allocator: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, i: usize, style: cascade.Style, initial_color: ?cascade.Color, sheet: ?*const cascade.Program) !*const svg_shapes.Picture {
    if (style.width == null or style.width.? != .px or style.width.?.px == 0 or
        fixedHeight(style.height) == null or fixedHeight(style.height) == 0)
        return error.UnsupportedSvgViewport;
    return attachSvgPictureToMeasuredViewport(allocator, doc, indexes, i, style, initial_color, sheet, .{
        .x = 0, .y = 0, .width = @floatFromInt(style.width.?.px), .height = @floatFromInt(fixedHeight(style.height).?),
    });
}

const DirectSvgFill = struct {
    host: u16,
    inherited: cascade.Computed,
    allocator: std.mem.Allocator,
    scratch: std.mem.Allocator,
};

fn attachSvgPictureToMeasuredViewport(allocator: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, i: usize, style: cascade.Style, initial_color: ?cascade.Color, sheet: ?*const cascade.Program, viewport: svg_shapes.Band) !*const svg_shapes.Picture {
    return attachSvgPictureToViewport(allocator, doc, indexes, i, style, initial_color, sheet, viewport, null);
}

fn attachBlockSvgPictureWithFill(allocator: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, i: usize, svg_computed: cascade.Computed, initial_color: ?cascade.Color, sheet: *const cascade.Program, viewport: svg_shapes.Band) !*const svg_shapes.Picture {
    return attachSvgPictureToViewport(allocator, doc, indexes, i, svg_computed.style, initial_color, sheet, viewport, .{
        .host = @intCast(i),
        .inherited = svg_computed,
        .allocator = allocator,
        .scratch = scratch,
    });
}

fn attachSvgPictureToViewport(allocator: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, i: usize, style: cascade.Style, initial_color: ?cascade.Color, sheet: ?*const cascade.Program, viewport: svg_shapes.Band, direct: ?DirectSvgFill) !*const svg_shapes.Picture {
    // Caller has certified there are no style rules capable of reaching a
    // cloned path. An inline host declaration wins its presentation attr.
    const inherited: svg_shapes.Paint = if (style.fill) |fill| switch (fill) {
        .none => .none,
        .current_color => .current_color,
        .rgb => |c| .{ .rgb = c },
    } else paint: {
        for (indexes[i].element.?.attributes) |attr|
            if (dom.eq(attr.name, "fill")) break :paint try svg_shapes.optionalPaint(attr.value);
        break :paint .{ .rgb = .{ .r = 0, .g = 0, .b = 0 } };
    };
    const stroke: svg_shapes.Paint = switch (style.stroke orelse .none) {
        .none => .none,
        .current_color => .current_color,
        .rgb => |rgb| .{ .rgb = rgb },
    };
    const stroke_width = if (style.stroke_width) |value| value.scalar else 1;
    const reader_state: SvgAttributes = .{ .doc = doc, .indexes = indexes, .sheet = sheet, .support_direct_fill = direct };
    const result = try allocator.create(svg_shapes.Picture);
    result.* = try svg_shapes.extract(doc, .{
        .ptr = &reader_state,
        .get = SvgAttributes.read,
        .proof = SvgAttributes.known,
        .direct_path_fill = if (direct != null) SvgAttributes.directPathFill else null,
    }, i, inherited, stroke, stroke_width, style.color orelse initial_color orelse .{ .r = 0, .g = 0, .b = 0 }, viewport);
    return result;
}

const RowStage = struct {
    button_node: usize,
    icon_node: usize,
    name: []const u8,
    box: fixed_row.Rect,
    icon: fixed_row.Rect,
    caret: fixed_row.Rect,
    paint_order: i64,
    button_bg: cascade.Color,
    button_edges: ?BorderEdges,
    button_radii: cascade.PaintRadius.Specified,
    button_padding: layout.Insets,
    caret_edges: BorderEdges,
    picture: *const svg_shapes.Picture,

    fn geometry(viewport: fixed_row.Rect, source_id: u32, actionable: bool, opt: layout.Options, line: usize) !layout.Box {
        const raw = try fixed_row.documentRect(viewport, opt.scroll_y);
        const vertical: layout.VerticalGeometry = .{ .y_64 = raw.y, .height_64 = raw.height };
        const horizontal: layout.HorizontalGeometry = .{ .x_px64 = raw.x, .width_px64 = raw.width, .content_px64 = raw.width };
        const box = horizontal.project(vertical);
        const visible = layout.clipVertical(box, vertical.optional(), opt.height, opt.scroll_y) orelse return error.UnsupportedFixedIntrinsicViewport;
        return .{
            .id = source_id,
            .rect = box,
            .visible = visible.rect,
            .precise = vertical.optional(),
            .visible_precise = visible.precise,
            .horizontal = horizontal,
            .first_line = line,
            .line_count = 0,
            .actionable = actionable,
        };
    }

    fn publish(stage: RowStage, target: *Frame, opt: layout.Options) !void {
        // The eligible flex row paints the actual border triangle. Keep
        // degenerate or fractional device rows uncertified until their
        // wedge raster is verified rather than rounding CSS geometry away.
        if (stage.caret.height < 2 * fixed_row.unit or stage.caret.y % fixed_row.unit != 0)
            return error.UnsupportedFixedIntrinsicRaster;
        const rounded = !cascade.PaintRadius.squareAll(stage.button_radii);
        if (rounded) {
            // This initial CSS border and opaque background describe one
            // solid rounded shell. Share the precise author-painted control
            // contour and hit test; do not substitute a rectangular action.
            const edges = stage.button_edges orelse return error.UnsupportedFixedIntrinsicRaster;
            const top = edges.top;
            if (top.style != .solid or top.width == 0 or top.color == null or
                stage.button_bg.a != 255 or !std.meta.eql(top.color.?, stage.button_bg) or
                !std.meta.eql(top, edges.right) or !std.meta.eql(top, edges.bottom) or !std.meta.eql(top, edges.left))
                return error.UnsupportedFixedIntrinsicRaster;
            const v: layout.VerticalGeometry = .{ .y_64 = stage.box.y, .height_64 = stage.box.height };
            const h: layout.HorizontalGeometry = .{ .x_px64 = stage.box.x, .width_px64 = stage.box.width, .content_px64 = stage.box.width };
            const raster = v.snapRect(h.project(v).x, h.project(v).width);
            _ = cascade.PaintRadius.resolve(stage.button_radii, @floatFromInt(raster.width), @floatFromInt(raster.height)) catch
                return error.UnsupportedFixedIntrinsicRaster;
        }
        const first = target.result.boxes_written;
        if (first + 3 > target.boxes.len) return error.InputLimit;
        const line = target.result.lines_written;
        const button_id: u32 = @intCast(stage.button_node + 1);
        const icon_id: u32 = @intCast(stage.icon_node + 1);
        const button = try geometry(stage.box, button_id, true, opt, line);
        const button_viewport = button.visible orelse return error.UnsupportedFixedIntrinsicViewport;
        for (target.boxes[0..first]) |prior| {
            const prior_viewport = prior.geometry.visible orelse continue;
            if ((prior.geometry.actionable or prior.paint_order >= stage.paint_order) and intersects(button_viewport, prior_viewport))
                return error.UnsupportedFixedIntrinsicOverlap;
        }
        target.boxes[first] = .{
            .geometry = button,
            .color = null,
            .source_node = button_id,
            .control = false, // Author-painted CSS background rather than a UA appearance.
            .disabled = false,
            .background_color = stage.button_bg,
            .border_edges = stage.button_edges,
            .radii = stage.button_radii,
            .used_padding = stage.button_padding,
            .control_group = if (rounded) button_id else null,
            .control_group_scroll_y = if (rounded) opt.scroll_y else 0,
            .paint_order = stage.paint_order,
            .intrinsic_overlay = true,
        };
        target.boxes[first + 1] = .{
            .geometry = try geometry(stage.icon, icon_id, false, opt, line),
            .color = null,
            .source_node = icon_id,
            .control = false,
            .disabled = false,
            .paint_order = stage.paint_order,
            .intrinsic_overlay = true,
        };
        target.boxes[first + 2] = .{
            .geometry = try geometry(stage.caret, button_id + (@as(u32, 1) << 30), false, opt, line),
            .color = null,
            .source_node = 0,
            .control = false,
            .disabled = false,
            .border_edges = stage.caret_edges,
            .paint_order = stage.paint_order,
            .intrinsic_overlay = true,
        };
        @memset(target.spans[first..][0..3], .{});
        try target.appendClippedActionName(first, stage.name);
        try target.appendSvg(first + 1, stage.picture, false);
        target.result.boxes_written += 3;
    }
};

fn intersects(a_rect: layout.Rect, b_rect: layout.Rect) bool {
    return a_rect.x < b_rect.x + b_rect.width and b_rect.x < a_rect.x + a_rect.width and
        a_rect.y < b_rect.y + b_rect.height and b_rect.y < a_rect.y + a_rect.height;
}

fn fixedInlineMargin(value: ?cascade.MarginLength, fractional: bool) !u32 {
    return switch (value orelse return 0) {
        .px => |px| if (px >= 0) @as(u32, @intCast(px)) * fixed_row.unit else error.UnsupportedFixedIntrinsicMargin,
        .px64 => |px| if (fractional and px >= 0) @intCast(px) else error.UnsupportedFixedIntrinsicMargin,
        else => error.UnsupportedFixedIntrinsicMargin,
    };
}

fn pxFixedInset(value: ?cascade.Offset) !u32 {
    const inset = value orelse return error.UnsupportedFixedIntrinsicInset;
    return switch (inset) {
        .px => |px| if (px >= 0) @as(u32, @intCast(px)) * fixed_row.unit else error.UnsupportedFixedIntrinsicInset,
        else => error.UnsupportedFixedIntrinsicInset,
    };
}

fn isAnyFlexJustify(value: cascade.JustifyContent) bool {
    return value == .flex_start or value == .start or value == .space_between;
}

fn flatFlexStackPosition(style: cascade.Style) bool {
    const pos = style.position orelse .static;
    return pos == .static or (pos == .relative and
        (style.z_index == null or style.z_index.? == .auto) and
        isAutoPositionInset(style.top) and isAutoPositionInset(style.right) and
        isAutoPositionInset(style.bottom) and isAutoPositionInset(style.left));
}

/// Pinned Chromium treats the legacy blink element as an inert, unreplaced
/// HTMLElement. A proved empty leaf can therefore use ordinary flex
/// blockification, without changing its source ID, width or flex factors.
fn inertLegacyFlexLeaf(doc: dom.Document, i: usize, attrs: []const cascade.Attribute, style: cascade.Style) bool {
    if (doc.nodes[i].kind != .element or !dom.eq(doc.nodes[i].value, "blink") or
        (i + 1 < doc.nodes.len and doc.nodes[i + 1].parent == @as(u16, @intCast(i))) or
        style.display != .inline_block or style.width == null or style.width.? != .px or
        style.width.?.px == 0 or style.width.?.px > layout.max_viewport_axis or style.height != null or
        style.min_width != null or style.max_width != null or style.min_height != null or style.max_height != null or
        style.aspect_ratio != null or style.z_index != null or !staticFlexStackStyle(style) or
        !stickyViewportVisible(style) or hiddenVisibility(style) or style.box_shadow != null or
        style.outline_style != null or style.hasCornerPaint() or hasPhysicalBorder(style) or
        hasBackgroundImage(style) or (style.background_color != null and style.background_color.?.a != 0) or
        !std.meta.eql(paddingFor(style, 0) orelse layout.Insets{}, layout.Insets{}) or percentagePaddingFor(style).any() or
        !zeroRowMargins(style) or style.hasColumns())
        return false;
    for (attrs) |attr| {
        if (!isAny(attr.name, &.{ "id", "class" }) and !std.ascii.startsWithIgnoreCase(attr.name, "data-"))
            return false;
    }
    return true;
}

fn staticFlexStackStyle(style: cascade.Style) bool {
    const caps = style.contain orelse cascade.Containment{};
    return (style.opacity orelse 1) == 1 and style.isolation != .isolate and
        style.transform == null and style.translate == null and !hasTranslation(style) and
        !sizeContainer(style) and !caps.paint and !caps.layout and
        style.clip == null and style.clip_path == null and
        (style.filter == null or style.filter.? == .none) and style.backdrop_filter == null and
        (style.float orelse .none) == .none;
}

/// Temporary flat order represents this real context only while its own
/// positive level has no competing scoped-effect hierarchy. Its source-owned
/// children inherit one rank, with stable preorder among those primitives.
/// No CSS declaration is removed and no compositor-reference bounds are read.
fn buildOwnedFlexStack(plans: []const Plan, placements: []const positioned.Placement, doc: dom.Document, ranks: *[layout.max_blocks]?i64) !void {
    const needed = for (plans) |plan| {
        if (plan.owned_flex_stack) break true;
    } else false;
    if (!needed) return;
    var first_group: ?usize = null;
    var groups: usize = 0;
    for (plans, placements, 0..) |plan, placement, i| {
        const parent = plan.flow_parent orelse plan.admitted_flex_owner;
        if (parent) |at| if (at >= i) return error.UnsupportedPositionScope;
        const inherited = if (parent) |at| ranks[at] else null;
        if (plan.owned_flex_stack) {
            const row = plan.admitted_flex_owner orelse return error.UnsupportedPositionScope;
            const level = placement.level orelse return error.UnsupportedPositionScope;
            if (groups == 8 or level <= 0 or inherited != null or placement.position != .static or
                plan.flow_parent != null or !plan.flex_item or plan.flex_row != null or !plans[row].owned_intrinsic_inner or
                (first_group != null and first_group.? != row))
                return error.UnsupportedPositionScope;
            first_group = row;
            groups += 1;
            ranks[i] = @as(i64, level) * 2 + 1;
        } else if (inherited) |rank| {
            // One relative auto-offset title is already neutralized by its
            // own structural proof. An absolute, transformed, or nested
            // stacking descendant requires full context paint phases.
            const at = parent.?;
            if ((!plan.owned_relative_title and !plans[at].owned_relative_title) or placement.position != .static or
                placement.level != null or plan.navigation_href != null or plan.block or plan.generated or
                !staticFlexStackStyle(plan.style))
                return error.UnsupportedPositionScope;
            if (plan.id == 0 or plan.id > doc.nodes.len or plans[at].id == 0 or
                doc.nodes[plan.id - 1].parent != @as(?u16, @intCast(plans[at].id - 1)))
                return error.UnsupportedPositionScope;
            ranks[i] = rank;
        } else {
            // Refuse competing non-flat effects instead of allowing the
            // new group rank to leap across an unrelated stack boundary.
            if (!staticFlexStackStyle(plan.style) or (placement.level != null and
                (placement.position != .static or plan.flex_item or plan.grid_item != null)))
                return error.UnsupportedPositionScope;
            // A position-auto wrapper with an independent paint subtree
            // is a different phase; do not infer its hierarchy from rank.
            if (placement.position != .static) {
                if (!flatFlexStackPosition(plan.style) or plan.id == 0 or plan.id > doc.nodes.len)
                    return error.UnsupportedPositionScope;
                const contains_group = for (plans) |candidate| {
                    if (candidate.owned_flex_stack and candidate.id != 0 and candidate.id <= doc.nodes.len and
                        isDescendant(doc, candidate.id - 1, plan.id - 1)) break true;
                } else false;
                if (!contains_group and !plan.owned_zero_offset_grid) return error.UnsupportedPositionScope;
            }
        }
    }
    // Reject unattached DOM descendants (e.g. a newly live absolute panel)
    // even if withholding a flow edge would otherwise hide their identity.
    for (plans, 0..) |plan, i| {
        if (plan.id == 0 or plan.id > doc.nodes.len) return error.UnsupportedPositionScope;
        for (plans, 0..) |root, j| {
            if (!root.owned_flex_stack or i == j or
                !isDescendant(doc, plan.id - 1, @intCast(root.id - 1))) continue;
            if (ranks[i] != ranks[j]) return error.UnsupportedPositionScope;
        }
    }
}

fn validateZeroOffsetGridPaint(plans: []const Plan, placements: []const positioned.Placement, doc: dom.Document) !void {
    for (plans, placements, 0..) |grid, p, index| {
        if (!grid.owned_zero_offset_grid) continue;
        if (p.position != .relative or p.level != null or grid.id == 0 or grid.id > doc.nodes.len)
            return error.UnsupportedPositionScope;
        for (plans[index + 1 ..], placements[index + 1 ..], index + 1 ..) |child, place, j| {
            if (child.id == 0 or child.id > doc.nodes.len)
                return error.UnsupportedPositionScope;
            if (!isDescendant(doc, child.id - 1, grid.id - 1)) continue;
            if ((child.grid_owner != null and child.grid_owner.? != index) or place.position != .static or
                place.level != null or child.navigation_href != null or child.block or child.generated or
                !staticFlexStackStyle(child.style))
                return error.UnsupportedPositionScope;
            const parent = child.grid_owner orelse child.flow_parent orelse return error.UnsupportedPositionScope;
            if (parent < index or parent >= j) return error.UnsupportedPositionScope;
        }
    }
}

fn ownedIntrinsicFlowStyle(style: cascade.Style) bool {
    return (style.position orelse .static) == .static and (style.float orelse .none) == .none and
        (style.opacity orelse 1) == 1 and !hasTranslation(style) and !style.hasCornerPaint() and
        !style.hasColumns() and !hasBackgroundImage(style) and style.box_shadow == null and style.z_index == null and
        style.width == null and style.height == null and style.min_width == null and style.max_width == null and
        style.min_height == null and style.max_height == null and style.clip == null and
        (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible and
        zeroRowMargins(style);
}

fn zeroRowMargins(style: cascade.Style) bool {
    return cascade.MarginLength.isZero(style.margin_left) and cascade.MarginLength.isZero(style.margin_right) and
        cascade.MarginLength.isZero(style.margin_top) and cascade.MarginLength.isZero(style.margin_bottom);
}

fn noUsedSize(style: cascade.Style) bool {
    return style.width == null and style.height == null and style.min_width == null and style.max_width == null and
        style.min_height == null and style.max_height == null;
}

fn rowPadding(style: cascade.Style) !layout.Insets {
    return .{
        .top = if (style.padding_top == null) 0 else paddingPixels(style.padding_top) orelse return error.UnsupportedFixedIntrinsicPadding,
        .right = if (style.padding_right == null) 0 else paddingPixels(style.padding_right) orelse return error.UnsupportedFixedIntrinsicPadding,
        .bottom = if (style.padding_bottom == null) 0 else paddingPixels(style.padding_bottom) orelse return error.UnsupportedFixedIntrinsicPadding,
        .left = if (style.padding_left == null) 0 else paddingPixels(style.padding_left) orelse return error.UnsupportedFixedIntrinsicPadding,
    };
}

fn rowStyleBase(style: cascade.Style) bool {
    if (hiddenVisibility(style)) return false;
    return (style.opacity orelse 1) == 1 and (style.float orelse .none) == .none and (style.clear orelse .none) == .none and
        (style.pointer_events orelse .auto) == .auto and !hasTranslation(style) and !style.hasColumns() and
        (style.container_type orelse .normal) == .normal and (style.filter == null or style.filter == .none) and
        style.aspect_ratio == null and (style.box_shadow == null or style.box_shadow.? == .none) and style.text_decoration_line != .underline and
        (style.direction == null or style.direction == .ltr);
}

fn fixedChildDisplay(sheet: *const cascade.Program, doc: dom.Document, indexes: []const NodeInfo, child: usize, shell: ImpliedShell, inherited: cascade.Computed, scratch: std.mem.Allocator) !?cascade.Display {
    var ancestors: [cascade.max_ancestors]cascade.Element = undefined;
    var count: usize = 0;
    var at = doc.nodes[child].parent;
    while (at) |i| : (at = doc.nodes[i].parent) {
        if (count == ancestors.len) return error.ElementLimit;
        ancestors[count] = indexes[i].element orelse return error.InvalidStageTree;
        count += 1;
    }
    if (shell == .html_and_body) {
        if (count == ancestors.len) return error.ElementLimit;
        ancestors[count] = fragment_body;
        count += 1;
    }
    if (shell != .none) {
        if (count == ancestors.len) return error.ElementLimit;
        ancestors[count] = fragment_html;
        count += 1;
    }
    return sheet.computeDisplayOnly(indexes[child].element.?, ancestors[0..count], indexes[child].attrs.style, inherited, scratch);
}

/// A sibling block terminates the anonymous inline line. Reject any other
/// participating inline or unproved sibling box rather than use block flow
/// to approximate shared line breaking. Whitespace is checked on the tree.
fn solitaryInlineGrid(doc: dom.Document, indexes: []const NodeInfo, at: usize, sheet: *const cascade.Program, shell: ImpliedShell, parent: cascade.Computed, scratch: std.mem.Allocator) !bool {
    const within = doc.nodes[at].parent;
    for (doc.nodes, 0..) |node, i| {
        if (i == at or node.parent != within) continue;
        if (node.kind == .text) {
            for (node.value) |ch| if (!whitespace(ch)) return false;
            continue;
        }
        if (!normalBlockTag(node.value) and !dom.eq(node.value, "p")) return false;
        const display = try fixedChildDisplay(sheet, doc, indexes, i, shell, parent, scratch);
        if (display != null and display != .block and display != .none and display != .flow_root and display != .flex and display != .grid)
            return false;
    }
    return true;
}

fn simpleInlineGridStyle(style: cascade.Style) bool {
    return style.grid_template_columns == null and style.grid_template_rows == null and
        (style.grid_template_areas == null or style.grid_template_areas.?.rows == 0) and
        style.grid_auto_columns == null and style.grid_auto_rows == null and style.grid_auto_flow == null and
        style.row_gap == null and style.column_gap == null and style.justify_content == null and
        style.align_items == null and style.align_content == null and
        (style.position orelse .static) == .static and (style.float orelse .none) == .none and
        (style.clear orelse .none) == .none and (style.vertical_align orelse .baseline) == .baseline and
        (style.white_space orelse .normal) == .normal and (style.overflow_wrap orelse .normal) == .normal and
        style.direction != .rtl and (style.opacity orelse 1) == 1 and
        (style.text_align orelse .start) == .start and (style.text_align_last orelse .auto) == .auto and
        (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible and
        !style.hasColumns() and !hasTranslation(style) and !style.hasCornerPaint() and !hasBackgroundImage(style) and
        style.box_shadow == null and style.outline_style == null and style.container_type == null and
        style.text_decoration_line != .underline and style.text_wrap_style != .balance;
}

fn intrinsicButtonAppearance(style: cascade.Style) bool {
    if (style.appearance == null or style.appearance == .none) return true;
    // Opaque authored background and four authored solid edges displace
    // the stock button skin. Actual dimensions still come from the row.
    if ((style.appearance != .auto and style.appearance != .button) or style.background_color == null or style.background_color.?.a != 255) return false;
    const borders = style.borders orelse return false;
    if (borders.style_explicit_mask != 0b1111) return false;
    for (borders.edges) |edge| if (edge.style != .solid) return false;
    return true;
}

fn stockIntrinsicRow(alloc: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, host: usize, host_cs: cascade.Computed, opt: layout.Options) !?RowStage {
    const hs = host_cs.style;
    if (!isAny(doc.nodes[host].value, &.{ "div", "section", "aside" }) or !noUsedSize(hs) or
        (hs.display != null and hs.display != .block)) return null;
    var has_button = false;
    for (doc.nodes[host + 1 ..]) |node| {
        if (node.parent == @as(u16, @intCast(host)) and node.kind == .element and dom.eq(node.value, "button")) {
            has_button = true;
            break;
        }
    }
    if (!has_button) return null;
    if (!rowStyleBase(hs) or hasPhysicalBorder(hs) or hs.hasCornerPaint() or
        (hs.background_color != null and hs.background_color.?.a != 0) or hs.overflow_x != null or hs.overflow_y != null or
        !std.meta.eql(try rowPadding(hs), layout.Insets{}) or !cascade.MarginLength.isZero(hs.margin_left) or
        !cascade.MarginLength.isZero(hs.margin_top) or !isAutoPositionInset(hs.top) or !isAutoPositionInset(hs.left))
        return error.UnsupportedFixedIntrinsicHost;
    const rank = hs.z_index orelse return error.UnsupportedFixedIntrinsicStack;
    if (rank != .level or rank.level <= 0) return error.UnsupportedFixedIntrinsicStack;
    var button: ?usize = null;
    var bs: cascade.Computed = undefined;
    var pseudo: cascade.Style = undefined;
    for (doc.nodes[host + 1 ..], host + 1..) |node, i| {
        if (node.parent != @as(u16, @intCast(host))) continue;
        if (node.kind == .text) {
            if (dom.trim(node.value).len != 0) return error.UnsupportedFixedIntrinsicContent;
            continue;
        }
        // A closed branch remains in the immutable DOM and selector
        // roster. Only its winning display:none can avoid unused paint.
        if (!dom.eq(node.value, "button") and try fixedChildDisplay(sheet, doc, indexes, i, shell, host_cs, scratch) == .none)
            continue;
        var gp: GeneratedBoxes = .{};
        const child = try compute(sheet, doc, indexes, i, host_cs, alloc, scratch, shell, &gp, null);
        if (child.style.display == .none) continue;
        if (button != null or !dom.eq(node.value, "button") or !rowStyleBase(child.style) or
            child.style.display != .flex or gp.before != null or gp.first_letter != null)
            return error.UnsupportedFixedIntrinsicControl;
        pseudo = gp.after orelse return error.UnsupportedFixedIntrinsicCaret;
        button = i;
        bs = child;
    }
    const i = button orelse return error.UnsupportedFixedIntrinsicControl;
    const style = bs.style;
    if (!noUsedSize(style) or !zeroRowMargins(style) or (style.position orelse .static) != .static or
        (style.flex_direction orelse .row) != .row or (style.flex_wrap orelse .nowrap) != .nowrap or
        (style.align_items orelse .normal) != .center or
        (style.justify_content != null and style.justify_content != .normal) or
        (style.background_color orelse return error.UnsupportedFixedIntrinsicControl).a != 255 or
        !intrinsicButtonAppearance(style) or style.font_size == null or
        style.overflow_x != null or style.overflow_y != null or
        (style.row_gap orelse 0) != 0 or style.flexGridColumnGap() != 0)
        return error.UnsupportedFixedIntrinsicControl;
    const elem = indexes[i].element.?;
    if (elem.disabled) return error.UnsupportedFixedIntrinsicControl;
    var name: ?[]const u8 = null;
    var button_type = false;
    for (elem.attributes) |attr| {
        if (dom.eq(attr.name, "type") and dom.eq(attr.value, "button")) button_type = true;
        if (dom.eq(attr.name, "aria-label")) name = attr.value;
        if (isAny(attr.name, &.{ "aria-labelledby", "role", "tabindex", "contenteditable" })) return error.UnsupportedFixedIntrinsicControl;
    }
    if (!button_type or name == null) return error.UnsupportedFixedIntrinsicControl;

    var icon: ?usize = null;
    var icon_style: cascade.Style = .{};
    for (doc.nodes[i + 1 ..], i + 1..) |node, j| {
        if (node.parent != @as(u16, @intCast(i))) continue;
        if (node.kind == .text) {
            if (dom.trim(node.value).len != 0) return error.UnsupportedFixedIntrinsicContent;
            continue;
        }
        var gp: GeneratedBoxes = .{};
        const child = try compute(sheet, doc, indexes, j, bs, alloc, scratch, shell, &gp, null);
        if (child.style.display == .none) continue;
        if (gp.active() or gp.first_letter != null) return error.UnsupportedFixedIntrinsicContent;
        if ((child.style.clip == .empty_rect or clipTag(child.style.clip_path) == .empty_border_box) and
            passiveEmptyClip(child.style, node.value, true, false))
        {
            for (indexes[j].element.?.attributes) |attr|
                if (isAny(attr.name, &.{ "contenteditable", "tabindex", "role" })) return error.UnsupportedClipInteraction;
            for (doc.nodes[j + 1 ..]) |descendant| {
                if (descendant.parent != @as(u16, @intCast(j))) continue;
                if (descendant.kind == .element) return error.UnsupportedClipDescendant;
            }
            continue;
        }
        if (icon != null or !dom.eq(node.value, "svg") or !rowStyleBase(child.style) or
            (child.style.position orelse .static) != .static or child.style.hasCornerPaint() or hasPhysicalBorder(child.style) or
            (child.style.display != null and child.style.display != .inline_box and child.style.display != .inline_block and child.style.display != .block) or
            !std.meta.eql(try rowPadding(child.style), layout.Insets{}) or !cascade.MarginLength.isZero(child.style.margin_left) or
            !cascade.MarginLength.isZero(child.style.margin_right) or
            (child.style.flex_grow orelse 0) != 0 or (child.style.order orelse 0) != 0 or
            child.style.min_width != null or child.style.max_width != null or child.style.min_height != null or child.style.max_height != null)
            return error.UnsupportedFixedIntrinsicIcon;
        icon = j;
        icon_style = child.style;
    }
    const j = icon orelse return error.UnsupportedFixedIntrinsicIcon;

    const foreground = style.color orelse cascade.Color{ .r = 0, .g = 0, .b = 0 };
    const arrows = resolveBorderEdges(pseudo.borders orelse return error.UnsupportedFixedIntrinsicCaret, pseudo.color orelse foreground);
    if (!rowStyleBase(pseudo) or !noUsedSize(pseudo) or (pseudo.position orelse .static) != .static or
        (pseudo.display != .inline_block and pseudo.display != .block) or
        !std.meta.eql(try rowPadding(pseudo), layout.Insets{}) or !cascade.MarginLength.isZero(pseudo.margin_top) or
        !cascade.MarginLength.isZero(pseudo.margin_right) or !cascade.MarginLength.isZero(pseudo.margin_bottom) or
        pseudo.hasCornerPaint() or (pseudo.background_color != null and pseudo.background_color.?.a != 0) or
        arrows.top.width == 0 or arrows.left.width != arrows.top.width or arrows.left.width != arrows.right.width or arrows.bottom.width != 0 or
        (arrows.top.color orelse return error.UnsupportedFixedIntrinsicCaret).a != 255 or
        (if (arrows.left.color) |color| color.a != 0 else false) or
        (if (arrows.right.color) |color| color.a != 0 else false))
        return error.UnsupportedFixedIntrinsicCaret;
    const pads = try rowPadding(style);
    const edges = if (style.borders) |br| resolveBorderEdges(br, foreground) else null;
    const inset: fixed_row.Sides = .{
        .left = (pads.left + if (edges) |e| e.left.width else 0) * fixed_row.unit,
        .right = (pads.right + if (edges) |e| e.right.width else 0) * fixed_row.unit,
        .top = (pads.top + if (edges) |e| e.top.width else 0) * fixed_row.unit,
        .bottom = (pads.bottom + if (edges) |e| e.bottom.width else 0) * fixed_row.unit,
    };
    const picture = try attachSvgPicture(alloc, doc, indexes, j, icon_style, foreground, sheet);
    var placed: [2]fixed_row.Rect = undefined;
    const bounds = try fixed_row.layout(.{
        .viewport_width = opt.width * fixed_row.unit,
        .viewport_height = opt.height * fixed_row.unit,
        .end = try pxFixedInset(hs.right) + try fixedInlineMargin(hs.margin_right, false),
        .bottom = try pxFixedInset(hs.bottom) + try fixedInlineMargin(hs.margin_bottom, false),
        .inset = inset,
    }, &.{
        .{ .width = icon_style.width.?.px * fixed_row.unit, .height = fixedHeight(icon_style.height).? * fixed_row.unit, .margins = .{ .top = try fixedInlineMargin(icon_style.margin_top, false), .bottom = try fixedInlineMargin(icon_style.margin_bottom, false) } },
        .{ .width = (arrows.left.width + arrows.right.width) * fixed_row.unit, .height = arrows.top.width * fixed_row.unit, .margins = .{ .left = try fixedInlineMargin(pseudo.margin_left, true) } },
    }, &placed);
    return .{
        .box = bounds,
        .icon = placed[0],
        .caret = placed[1],
        .button_node = i,
        .icon_node = j,
        .picture = picture,
        .name = name.?,
        .paint_order = @as(i64, rank.level) * 2 + 1,
        .button_edges = edges,
        .button_bg = style.background_color.?,
        .button_radii = style.paintRadii(),
        .button_padding = pads,
        .caret_edges = arrows,
    };
}

fn buildDocument(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, attrs: ?[]const TreeAttrs, options: layout.Options, prefs: Preferences, loader: ?StylesheetLoader, receipt: ?*Certification, out: *Frame) !void {
    var inline_css: [cascade.max_source]u8 = undefined;
    // Linked bytes can already have passed a larger, explicit source
    // admission bound. Keep that compiler scratch out of the call stack;
    // do not grow the compiled cascade's independent shape limits.
    const linked_limit: usize = if (prefs.expanded_capture_css_budget) limit: {
        if (receipt == null or loader == null or !prefs.capture_sheet_budget) return error.UnsupportedStylesheetPolicy;
        break :limit expanded_capture_css_byte_limit;
    } else if (receipt != null) certified_stylesheet_byte_limit else stylesheet_byte_limit;
    const linked_css = if (loader != null) try allocator.alloc(u8, linked_limit) else null;
    defer if (linked_css) |owned| allocator.free(owned);
    const css = linked_css orelse &inline_css;
    // DOM scratch scales with this document, not maximum admission.
    const ignored = try allocator.alloc(bool, doc.nodes.len);
    defer allocator.free(ignored);
    // Preserve the legacy parser's CSS error precedence.
    var original_css_hash: std.crypto.hash.sha2.Sha256 = .init(.{});
    var loaded_ahem = false;
    const marks: []author_layers.Mark = if (receipt != null) try allocator.alloc(author_layers.Mark, author_layers.max_layered_rules) else &.{};
    defer if (marks.len != 0) allocator.free(marks);
    var layer_plan = author_layers.Plan.init(marks);
    var property_storage: std.heap.ArenaAllocator = .init(allocator);
    defer property_storage.deinit();
    var registrations: @import("property_registration_sink.zig").Registry = .{ .arena = property_storage.allocator() };
    if (prefs.authored_container_generation) |generation| {
        if (generation == 0 or attrs != null or receipt == null or loader != null or prefs.pinned_ahem != null or
            prefs.body_geometry != .standards_block_fixture or prefs.reference_runtime != .chromium_158_linux_headless_stock or
            !initialFocusAbsent(prefs, source))
            return error.UnprovenContainerFrame;
    }
    var animation_roster: InitialKeyframes.Roster = .{ .arena = property_storage.allocator() };
    const initial_keyframes = receipt != null and prefs.reference_runtime == .chromium_158_linux_headless_stock and
        prefs.initial_focus == .fresh_scripts_off and prefs.scroll_behavior == .static_fixed_offset and
        !prefs.navigation_links and prefs.authored_container_generation == null;
    var container_source: ?[]const u8 = null;
    const raw_len = if (attrs == null) try collectStyles(allocator, source, doc, css, options, prefs, null, loader, ignored, receipt, &original_css_hash, &loaded_ahem, &layer_plan, &registrations, if (initial_keyframes) &animation_roster else null, if (prefs.authored_container_generation != null) &container_source else null) else 0;
    const indexes = try allocator.alloc(NodeInfo, doc.nodes.len);
    defer allocator.free(indexes);
    // Node and document byte caps remain independent. Captured document
    // attribute indexes use a separate bounded heap allocation.
    const fixed_capture_attributes = receipt != null and loader != null and attrs == null and
        prefs.capture_sheet_budget and !prefs.navigation_links and prefs.initial_focus == .fresh_scripts_off and
        prefs.reference_runtime == .chromium_158_linux_headless_stock;
    const attr_cap: usize = if (fixed_capture_attributes) max_fixed_capture_attributes else max_attributes;
    const attr_storage = try allocator.alloc(cascade.Attribute, if (attrs != null) max_attributes else @min(attr_cap, source.len));
    defer allocator.free(attr_storage);
    // collectStyles has already authenticated the exact source and completed the
    // catalog. A same-origin linked page alone does not opt into this budget.
    const authenticated_archive = fixed_capture_attributes and if (prefs.capture_faces) |sink|
        sink.prepare != null and sink.complete != null
    else
        false;
    const archive_class_reference = if (authenticated_archive) prefs.archive_class_reference else null;
    if (prefs.archive_class_reference != null and archive_class_reference == null)
        return error.UnsupportedCharacterReferenceScope;
    const decoded_attributes = try allocator.alloc(u8, if (prefs.html_character_reference != null or archive_class_reference != null) 2 * source.len else source.len);
    defer allocator.free(decoded_attributes);
    var attribute_buffer: AttributeBuffer = .{
        .storage = attr_storage,
        .decoded = decoded_attributes,
        .html_character_reference = prefs.html_character_reference,
        .authenticated_class_reference = archive_class_reference,
        .stock_unquoted_anchor_href = fixed_capture_attributes,
    };
    const implied_shell = if (attrs == null) impliedShell(doc) else .none;
    const previous_element = try allocator.alloc(?usize, doc.nodes.len);
    defer allocator.free(previous_element);

    const react_metadata = authenticated_archive and reactMetadataIdentity(source);
    var archive_classes: std.heap.ArenaAllocator = .init(allocator);
    defer archive_classes.deinit();
    try indexElements(source, attrs, doc, indexes, &attribute_buffer, previous_element, implied_shell, prefs.recovered_static_xhtml, if (authenticated_archive) archive_classes.allocator() else null, react_metadata);
    const fixed_stock_interaction = receipt != null and attrs == null and
        prefs.reference_runtime == .chromium_158_linux_headless_stock and prefs.body_geometry == .standards_block_fixture and
        prefs.initial_pointer_outside and prefs.scroll_behavior == .static_fixed_offset and initialFocusAbsent(prefs, source);
    const initial_target_absent = prefs.fragmentless_initial_snapshot and fixed_stock_interaction and
        implied_shell == .none and !prefs.navigation_links and options.scroll_y == 0 and
        !prefs.recovered_static_html and !prefs.recovered_static_xhtml and prefs.authored_container_generation == null and
        // An unmanaged meta refresh can navigate even with scripting off.
        // Ambiguous text conservatively disables the witness.
        std.ascii.findIgnoreCase(source, "http-equiv") == null;
    const initial_form_state = fixed_stock_interaction and options.scroll_y == 0 and !prefs.navigation_links and
        !prefs.recovered_static_html and !prefs.recovered_static_xhtml and prefs.authored_container_generation == null;
    if (fixed_stock_interaction) for (indexes, 0..) |*info, i| {
        const element = if (info.element) |*e| e else continue;
        element.focus = false;
        element.focus_within = false;
        if (initial_target_absent) element.fragment_target = false;
        if (initial_form_state and isAny(element.tag, &.{ "input", "textarea", "select", "button" })) exact: {
            var ancestor = doc.nodes[i].parent;
            while (ancestor) |parent| : (ancestor = doc.nodes[parent].parent)
                if (isAny(doc.nodes[parent].value, &.{ "svg", "math", "template", "noscript" })) break :exact;
            const state = @import("initial_placeholder.zig");
            element.form_requirement = state.requirement(element.tag, element.attributes);
            if (dom.eq(element.tag, "input")) {
                element.placeholder_shown = state.input(element.attributes);
            } else if (dom.eq(element.tag, "textarea")) {
                const rcdata = if (i + 1 < doc.nodes.len and doc.nodes[i + 1].parent == @as(u16, @intCast(i))) raw: {
                    if (doc.nodes[i + 1].kind != .text) break :exact;
                    break :raw doc.nodes[i + 1].value;
                } else "";
                element.placeholder_shown = state.textarea(element.attributes, rcdata);
            }
        }
        if (dom.eq(element.tag, "option")) element.checked_unproved = true;
        if (dom.eq(element.tag, "input")) {
            const kind = info.attrs.kind orelse continue;
            if (dom.eq(kind, "radio")) element.checked_unproved = true;
            if (dom.eq(kind, "checkbox")) for (element.attributes) |attr| {
                if (dom.eq(attr.name, "checked")) {
                    element.checked = true;
                    break;
                }
            };
        }
    };
    if (prefs.navigation_links) {
        for (indexes) |entry| if (entry.element) |element| {
            if (dom.eq(element.tag, "base")) return error.UnsupportedNavigationBase;
            for (element.attributes) |attribute| {
                if (dom.eq(attribute.name, "inert")) return error.UnsupportedNavigationInert;
            }
        };
    }
    if (receipt) |trace| {
        for (doc.nodes, indexes) |node, entry| {
            if (node.kind != .element or !dom.eq(node.value, "meta")) continue;
            for (entry.element.?.attributes) |attr| {
                if (!dom.eq(attr.name, "name")) continue;
                if (!dom.eq(attr.value, "color-scheme")) break;
                trace.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = "MetaColorSchemeUnproven" };
                return error.UncertifiedStylesheet;
            }
        }
    }
    const css_len = if (attrs != null) try collectStyles(allocator, source, doc, css, options, prefs, indexes, loader, ignored, receipt, &original_css_hash, &loaded_ahem, &layer_plan, &registrations, if (initial_keyframes) &animation_roster else null, null) else raw_len;
    const sheet = try allocator.create(cascade.Program);
    defer allocator.destroy(sheet);
    var proof_storage: std.heap.ArenaAllocator = .init(allocator);
    defer proof_storage.deinit();
    if (prefs.scroll_behavior == .static_fixed_offset) {
        if (receipt) |trace| {
            const digest = original_css_hash.finalResult();
            trace.source_sha256 = std.fmt.bytesToHex(digest, .lower);
        }
        for (indexes) |*entry| if (entry.attrs.style) |style| {
            const project_cursor = prefs.noCursorPaint() and std.ascii.findIgnoreCase(style, "cursor") != null;
            const project_touch_callout = fixed_stock_interaction and std.ascii.findIgnoreCase(style, "-webkit-touch-callout") != null;
            if (!fixedScrollKeyPresent(style) and !project_cursor and !project_touch_callout) continue;
            if (style.len > max_inline) return error.InlineStyleLimit;
            if (std.mem.indexOfAny(u8, style, "{}&") != null) return error.UnsupportedInlineSyntax;
            const copy = try proof_storage.allocator().dupe(u8, style);
            const projected = projectFixedScrollBody(copy) catch |err| {
                if (receipt) |trace| trace.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = @errorName(err) };
                return err;
            };
            const cursor = if (project_cursor) certifyStaticCursorBody(copy) catch |err| {
                if (receipt) |trace| trace.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = @errorName(err) };
                return err;
            } else 0;
            if (receipt) |trace| trace.static_cursor_declarations += cursor;
            const touch_callout = if (project_touch_callout) try projectStockTouchCalloutBody(copy) else 0;
            if (projected != 0 or cursor != 0 or touch_callout != 0) entry.attrs.style = copy;
            if (receipt) |trace| trace.fixed_scroll_declarations += projected;
        };
    }
    var layered_proof = certified.Layers{
        .plan = &layer_plan,
        .out = try proof_storage.allocator().alloc(cascade.RuleLayer, @min(layer_plan.marked, author_layers.max_proof_rules)),
    };
    const candidate: ?collector.Candidate = if (container_source) |raw| collected: {
        for (indexes, ignored, doc.nodes) |entry, skip, node| {
            if (entry.attrs.style) |inline_height| {
                if (!cascade.definiteInlineHostHeight(inline_height)) return error.UnprovenContainerFrame;
            }
            if (skip and node.kind == .element and isAny(node.value, &.{ "style", "link" }))
                return error.UnprovenContainerFrame;
        }
        const proof_alloc = proof_storage.allocator();
        const selector_index = try Presence.init(proof_alloc, indexes, source, false, false, false, false);
        const compiled = try collector.collect(proof_alloc, raw, .{
            .generation = prefs.authored_container_generation.?,
            .width = options.width,
            .height = options.height,
            .motion = prefs.motion,
            .scheme = prefs.color,
        }, .{
            .ctx = &selector_index,
            .contains = Presence.contains,
            .containsExactAttribute = Presence.containsExactAttribute,
        });
        const scope = receipt.?.scope;
        const doc_hash = receipt.?.document_sha256;
        receipt.?.* = compiled.certificate;
        receipt.?.scope = scope;
        receipt.?.document_sha256 = doc_hash;
        receipt.?.source_sha256 = std.fmt.bytesToHex(compiled.source_plan.sha256, .lower);
        break :collected compiled;
    } else null;
    const wide_capture_lists = fixed_stock_interaction and prefs.capture_sheet_budget and loader != null;
    // This immutable, scripts-off snapshot has no history provider, no
    // restore path, no user profile and no pending activation/navigation.
    var history_free_capture = wide_capture_lists and candidate == null and
        !prefs.recovered_static_html and !prefs.recovered_static_xhtml and !prefs.navigation_links;
    if (history_free_capture) for (indexes) |info| {
        const element = info.element orelse continue;
        if (dom.eq(element.tag, "base")) {
            history_free_capture = false;
            break;
        }
        if (!isAny(element.tag, &.{ "a", "area" })) continue;
        if (info.attrs.duplicate_href or !historyFreeHref(info.attrs.href)) {
            history_free_capture = false;
            break;
        }
    };
    if (history_free_capture) for (indexes, 0..) |*info, i| {
        const element = if (info.element) |*e| e else continue;
        if (!isAny(element.tag, &.{ "a", "area" })) continue;
        // HTML a/area href existence, including empty href. Do not guess
        // cross-namespace link semantics under this HTML-first profile.
        var parent = doc.nodes[i].parent;
        while (parent) |parent_index| : (parent = doc.nodes[parent_index].parent) {
            if (isAny(doc.nodes[parent_index].value, &.{ "math", "svg" })) break;
        }
        if (parent == null) element.history_free_hyperlink = info.attrs.href != null;
    };
    // In addition to authentic immutable bytes, selected profile has no
    // previous style, script/frame mutations, pointer/focus or navigation
    // and no scroll-linked starting state. Live @starting-style still
    // holds during flattening. This scope grants no transition sampler.
    const timeline_free_archive = authenticated_archive and fixed_stock_interaction and initial_keyframes and
        candidate == null and options.scroll_y == 0 and !prefs.recovered_static_html and !prefs.recovered_static_xhtml;
    const certified_capture_profile: cascade.SourceProfile = if (authenticated_archive)
        if (timeline_free_archive)
            (if (history_free_capture) .archive_initial_history_free_certified_linked else .archive_initial_certified_linked)
        else
            (if (history_free_capture) .archive_history_free_certified_linked else .archive_certified_linked)
    else if (history_free_capture)
        .history_free_certified_linked
    else
        .certified_linked;
    const compiler_source = if (candidate) |compiled| compiled.compiler_input else if (receipt) |trace| proof: {
        const original_digest = trace.source_sha256;
        defer {
            if (prefs.scroll_behavior == .static_fixed_offset) trace.source_sha256 = original_digest;
            if (layer_plan.count != 0) {
                // The projected declaration bytes alone cannot witness layer
                // precedence. Bind normalized rule offsets and semantic rank
                // alongside the source digest (without changing legacy IDs).
                var digest: std.crypto.hash.sha2.Sha256 = .init(.{});
                digest.update("author-layer-order/v1");
                digest.update(&trace.source_sha256);
                const ranks = layer_plan.ranks();
                for (layer_plan.storage[0..layer_plan.marked]) |mark| {
                    var offset: [8]u8 = undefined;
                    std.mem.writeInt(u64, &offset, mark.offset, .little);
                    digest.update(&offset);
                    digest.update(&.{ranks[mark.id]});
                }
                var result: [32]u8 = undefined;
                digest.final(&result);
                trace.source_sha256 = std.fmt.bytesToHex(result, .lower);
            }
        }
        for (doc.nodes, 0..) |node, i| {
            if (!ignored[i] or node.kind != .element or !isAny(node.value, &.{ "style", "link" })) continue;
            trace.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = "NestedStylesheetScopeUnproven" };
            return error.UncertifiedStylesheet;
        }
        const proof_allocator = proof_storage.allocator();
        var selector_index = try Presence.init(proof_allocator, indexes, source, prefs.recovered_static_html or prefs.recovered_static_xhtml, prefs.reference_runtime == .chromium_158_linux_headless_stock and
            prefs.scroll_behavior == .static_fixed_offset and
            prefs.body_geometry == .standards_block_fixture and attrs == null and
            (initialFocusAbsent(prefs, source) or prefs.allowsProgrammaticCss(.immutable_html)), fixed_stock_interaction and fixed_capture_attributes, archive_class_reference != null);
        const quiet_compounds = selector_index.nodes.len == doc.nodes.len and attrs == null and loader != null and
            prefs.reference_runtime == .chromium_158_linux_headless_stock and prefs.body_geometry == .standards_block_fixture and
            prefs.scroll_behavior == .static_fixed_offset and prefs.allowsProgrammaticCss(.immutable_html) and
            !selector_index.classes_unknown and !prefs.recovered_static_html and !prefs.recovered_static_xhtml;
        if (fixed_stock_interaction and implied_shell == .none and !selector_index.classes_unknown and
            !prefs.recovered_static_html and !prefs.recovered_static_xhtml)
            selector_index.topology = doc;
        if (fixed_stock_interaction and authenticated_archive and attrs == null and
            !prefs.recovered_static_html and !prefs.recovered_static_xhtml)
            selector_index.archive_marker_topology = doc;
        const styles = try proof_allocator.alloc([]const u8, indexes.len);
        var count: usize = 0;
        for (indexes) |entry| if (entry.attrs.style) |style_attr| {
            styles[count] = style_attr;
            count += 1;
        };
        const QuietFacts = @import("quiet_input_facts.zig").Facts;
        const quiet: QuietFacts = if (prefs.allowsProgrammaticCss(.immutable_html) and attrs == null)
            QuietFacts.fromImmutable(source)
        else
            .{};
        const bound_html_state = fixed_stock_interaction and fixed_capture_attributes and
            !prefs.recovered_static_html and !prefs.recovered_static_xhtml and source.len <= 128 * 1024 and
            std.unicode.utf8ValidateSlice(source) and std.mem.indexOfScalar(u8, source, 0) == null;
        break :proof try certified.projectLayeredWithOffsets(proof_allocator, allocator, css[0..css_len], styles[0..count], .{
            .ctx = &selector_index,
            .contains = Presence.contains,
            .containsExactAttribute = Presence.containsExactAttribute,
            .initial_pointer_outside = prefs.initial_pointer_outside,
            .programmatic_positive_terminal_hover_absent = prefs.allowsProgrammaticCss(.terminal_hover),
            .programmatic_paint_only_empty_rules = prefs.allowsProgrammaticCss(.literal_inert_metadata),
            .programmatic_positive_press_absent = prefs.allowsProgrammaticCss(.terminal_press),
            .initial_press_absent = fixed_stock_interaction,
            .stock_archived_interaction_attachment = bound_html_state,
            .stock_html_rtl_attr_absent = (bound_html_state or
                (authenticated_archive and fixed_stock_interaction and !prefs.recovered_static_html and !prefs.recovered_static_xhtml)) and
                @import("selector_reach.zig").staticHtmlRtlAttributeAbsentWithBudget(source, authenticated_archive),
            .prune_wide_type_lists = fixed_stock_interaction and fixed_capture_attributes,
            .matchesBoundedChain = if (selector_index.topology != null) Presence.matchesBoundedChain else null,
            .matchesQuietBoundedClasses = if (quiet_compounds) Presence.matchesQuietBoundedClasses else null,
            .markerAncestryPossible = if (selector_index.archive_marker_topology != null) Presence.markerAncestryPossible else null,
            .descendantAncestryPossible = if (selector_index.archive_marker_topology != null) Presence.descendantAncestryPossible else null,
            .initial_focus_absent = initialFocusAbsent(prefs, source),
            .programmatic_positive_focus_absent = prefs.allowsProgrammaticCss(.positive_focus),
            .stock_chromium_datetime_hosts_absent = quiet.datetime_absent or (prefs.reference_runtime == .chromium_158_linux_headless_stock and
                prefs.body_geometry == .standards_block_fixture and attrs == null and initialFocusAbsent(prefs, source) and
                datetime_hosts.definitelyNoDatetimeHosts(source)),
            .stock_chromium_details_marker_hosts_absent = fixed_stock_interaction and fixed_capture_attributes and
                std.ascii.findIgnoreCase(source, "<summary") == null and std.ascii.findIgnoreCase(source, "<details") == null,
            .stock_chromium_inner_spin_hosts_absent = quiet.inner_spin_absent or (prefs.reference_runtime == .chromium_158_linux_headless_stock and
                prefs.body_geometry == .standards_block_fixture and attrs == null and initialFocusAbsent(prefs, source) and
                (datetime_hosts.definitelyNoInnerSpinHosts(source) or
                    (authenticated_archive and fixed_stock_interaction and datetime_hosts.definitelyNoArchivedSpinHosts(source)))),
            .stock_fixed_archive_spin_parts = authenticated_archive and fixed_stock_interaction,
            .stock_fixed_capture_terminal_ua_parts = fixed_capture_attributes and fixed_stock_interaction,
            .stock_html_type_search_absent = quiet.search_absent or (prefs.reference_runtime == .chromium_158_linux_headless_stock and
                prefs.body_geometry == .standards_block_fixture and attrs == null and initialFocusAbsent(prefs, source) and
                (@import("search_type_absence.zig").definitelyAbsentWithBudget(source, .search, fixed_capture_attributes and fixed_stock_interaction) or
                    (authenticated_archive and fixed_stock_interaction and @import("search_type_absence.zig").definitelyAbsentInAuthenticatedArchive(source, .search)))),
            .stock_html_type_color_absent = quiet.color_absent or (prefs.reference_runtime == .chromium_158_linux_headless_stock and
                prefs.body_geometry == .standards_block_fixture and attrs == null and initialFocusAbsent(prefs, source) and
                @import("search_type_absence.zig").definitelyAbsentWithBudget(source, .color, fixed_capture_attributes and fixed_stock_interaction)),
            .archive_input_hosts_absent = authenticated_archive and fixed_stock_interaction and
                @import("search_type_absence.zig").noInputOpenerInArchive(source),
            .stock_html_type_file_absent = quiet.file_absent or (prefs.reference_runtime == .chromium_158_linux_headless_stock and
                prefs.body_geometry == .standards_block_fixture and attrs == null and initialFocusAbsent(prefs, source) and
                (@import("search_type_absence.zig").definitelyAbsentWithBudget(source, .file, fixed_capture_attributes and fixed_stock_interaction) or
                    (authenticated_archive and (@import("search_type_absence.zig").noInputOpenerInArchive(source) or
                        (fixed_stock_interaction and @import("search_type_absence.zig").definitelyAbsentInAuthenticatedArchive(source, .file)))))),
            .stock_html_type_range_absent = quiet.range_absent or (prefs.reference_runtime == .chromium_158_linux_headless_stock and
                prefs.body_geometry == .standards_block_fixture and attrs == null and initialFocusAbsent(prefs, source) and
                @import("search_type_absence.zig").definitelyAbsentWithBudget(source, .range, fixed_capture_attributes and fixed_stock_interaction)),
            // Disabledness can propagate from an ancestor fieldset or
            // optgroup. Check original HTML globally, not this input's attrs
            // or the projected tree. Encoded values cannot hide attr names.
            .stock_html_disabled_absent = quiet.disabled_absent or bound_html_state and
                !@import("selector_reach.zig").staticHtmlMayContainAttribute(source, "disabled"),
            .stock_html_aria_disabled_absent = quiet.aria_disabled_absent or bound_html_state and
                !@import("selector_reach.zig").staticHtmlMayContainAttribute(source, "aria-disabled"),
            .stock_fixed_control_type_subjects = bound_html_state,
            .stock_html_control_attrs = if (bound_html_state)
                @import("selector_reach.zig").ControlAttributes.fromValidatedHtml(source)
            else
                .{},
            // Explicit fresh, script-disabled, top-level fixed frame only.
            // Do not infer immutable HTML membership for XML/recovered or
            // mutable documents. The byte bound caps each proof lookup.
            .containsAttributeName = if (initialFocusAbsent(prefs, source) and attrs == null and source.len <= 64 * 1024 and
                std.unicode.utf8ValidateSlice(source) and std.mem.indexOfScalar(u8, source, 0) == null)
                Presence.containsAttributeName
            else if (quiet.list_absent)
                Presence.quietNoListAttribute
            else
                null,
        }, trace, if (layer_plan.count != 0) &layered_proof else null, switch (prefs.reference_runtime) {
            .chromium_158_linux_headless_stock => .chromium_158_linux_headless_stock,
            .unspecified => .portable,
        }, null, if (wide_capture_lists) certified_capture_profile else .linked);
    } else css[0..css_len];
    const source_profile: cascade.SourceProfile = if (loader != null) .linked else .inline_only;
    // Authentication of the document/origin/path/stylesheet transcript by
    // the existing asset broker grants rule storage only. In particular it
    // must not turn on CSS features restricted to other archive profiles.
    const measured_capture_rules = wide_capture_lists and fixed_capture_attributes and
        candidate == null and options.scroll_y == 0 and initialFocusAbsent(prefs, source) and
        !prefs.recovered_static_html and !prefs.recovered_static_xhtml and prefs.capture_faces != null and
        (if (prefs.offline_images) |images| images.verified else false);
    const exact_initial_archive = if (wide_capture_lists and timeline_free_archive) sized: {
        // These counts belong to the actual retained compiler source. The
        // existing document and linked-sheet transcript is authenticated
        // before this scope; do not depend on optional image trust.
        const trace = receipt.?;
        const normal_rules: usize = if (measured_capture_rules) cascade.max_archive_captured_rules else cascade.max_captured_rules;
        if (trace.rules_admitted <= normal_rules and trace.retained_selectors <= cascade.max_captured_selectors and
            trace.retained_compounds <= cascade.max_captured_parts) break :sized null;
        const capacity: cascade.ExactArchiveCapacity = .{
            .rules = trace.rules_admitted,
            .selectors = trace.retained_selectors,
            .compounds = trace.retained_compounds,
        };
        trace.exact_archive_capacity = capacity;
        break :sized capacity;
    } else null;
    const exact_quiet_linked = if (!wide_capture_lists and loader != null and attrs == null and candidate == null and
        prefs.allowsProgrammaticCss(.immutable_html) and prefs.reference_runtime == .chromium_158_linux_headless_stock and
        prefs.scroll_behavior == .static_fixed_offset and !prefs.recovered_static_html and !prefs.recovered_static_xhtml and
        receipt != null) sized: {
        const trace = receipt.?;
        const capacity: cascade.ExactArchiveCapacity = .{
            .rules = trace.rules_admitted,
            .selectors = trace.retained_selectors,
            .compounds = trace.retained_compounds,
        };
        trace.exact_archive_capacity = capacity;
        break :sized capacity;
    } else null;
    if (candidate) |compiled|
        try cascade.parseCompactLayeredInto(compiler_source, .container_inline, sheet, proof_storage.allocator(), compiled.layer_marks)
    else if (exact_quiet_linked) |capacity|
        try cascade.parseMeasuredQuietLinkedCapture(compiler_source, sheet, proof_storage.allocator(), if (layer_plan.count != 0) layered_proof.out[0..layered_proof.written] else null, capacity)
    else if (exact_initial_archive) |capacity|
        try cascade.parseExactInitialArchiveCapture(compiler_source, sheet, proof_storage.allocator(), if (layer_plan.count != 0) layered_proof.out[0..layered_proof.written] else null, certified_capture_profile, capacity)
    else if (measured_capture_rules)
        try cascade.parseMeasuredCertifiedCaptureFor(compiler_source, sheet, proof_storage.allocator(), if (layer_plan.count != 0) layered_proof.out[0..layered_proof.written] else null, certified_capture_profile)
    else if (wide_capture_lists)
        try cascade.parseCertifiedCaptureFor(compiler_source, sheet, proof_storage.allocator(), if (layer_plan.count != 0) layered_proof.out[0..layered_proof.written] else null, certified_capture_profile)
    else if (receipt != null and layer_plan.count != 0)
        try cascade.parseCompactLayeredInto(compiler_source, source_profile, sheet, proof_storage.allocator(), layered_proof.out[0..layered_proof.written])
    else if (receipt != null)
        try cascade.parseCompactInto(compiler_source, source_profile, sheet, proof_storage.allocator())
    else
        try cascade.parseInto(compiler_source, source_profile, sheet);
    if (timeline_free_archive) if (receipt) |trace| {
        trace.initial_transition_declarations += sheet.initialTransitionDeclarations();
    };
    if (prefs.offline_images) |images| {
        if (!images.verified) return error.UnprovedBackgroundCaptureScope;
        sheet.offline_images = images.query();
    }
    sheet.registrations = try registrations.finish(&layer_plan);
    sheet.initial_keyframes = if (initial_keyframes) animation_roster.sampler() else null;
    if (receipt) |trace| if (sheet.registrations.len != 0) {
        var hash: std.crypto.hash.sha2.Sha256 = .init(.{});
        hash.update("registered-author-properties/v1");
        hash.update(&trace.source_sha256);
        for (sheet.registrations) |entry| {
            hash.update(entry.name);
            hash.update(&.{ 0, @backingInt(entry.syntax), @intFromBool(entry.inherits), @intFromBool(entry.initial != null) });
            if (entry.initial) |initial| hash.update(initial);
            hash.update(&.{0});
        }
        trace.source_sha256 = std.fmt.bytesToHex(hash.finalResult(), .lower);
    };
    if (prefs.offline_images) |images| {
        const trace = receipt orelse return error.UnprovedBackgroundCaptureScope;
        var bound: std.crypto.hash.sha2.Sha256 = .init(.{});
        bound.update("paint-css-image-outcomes/v1");
        bound.update(&trace.source_sha256);
        bound.update(&images.receiptDigest());
        trace.source_sha256 = std.fmt.bytesToHex(bound.finalResult(), .lower);
    }
    // The linked one-shot host carries the same independent pointer/focus
    // facts as the old fixed snapshot. Neither fact suppresses a placeholder:
    // observeGenerated still refuses a matching visible input or textarea.
    const quiet_placeholder_scope = loader != null and prefs.plain_root_programmatic and
        prefs.allowsProgrammaticCss(.terminal_hover) and prefs.allowsProgrammaticCss(.positive_focus);
    const placeholder_input_scope = quiet_placeholder_scope or
        (prefs.initial_pointer_outside and initialFocusAbsent(prefs, source));
    if (sheet.has_placeholder and (candidate != null or receipt == null or !placeholder_input_scope or
        prefs.scroll_behavior != .static_fixed_offset or prefs.reference_runtime != .chromium_158_linux_headless_stock or
        prefs.body_geometry != .standards_block_fixture or attrs != null))
        return error.UnsupportedPlaceholderScope;
    sheet.certify_values = receipt != null;
    // DPR-one desktop border snapping is a geometry property of the
    // fixed comparator, independent of pointer, focus and after spacing.
    const quiet_stock_geometry = loader != null and receipt != null and attrs == null and candidate == null and
        prefs.plain_root_programmatic and prefs.reference_runtime == .chromium_158_linux_headless_stock and
        prefs.body_geometry == .standards_block_fixture and prefs.scroll_behavior == .static_fixed_offset;
    sheet.border_device_snap_1x = fixed_stock_interaction or
        (quiet_stock_geometry and prefs.allowsProgrammaticCss(.immutable_html));
    // Only :after receives this canonical px64 representation. General
    // generated plans still refuse unless a typed inline consumer owns it;
    // do not round ordinary margin-left to the border grid.
    sheet.generated_after_inline_margin_64 = fixed_stock_interaction or
        (quiet_stock_geometry and prefs.allowsProgrammaticCss(.literal_inert_metadata));
    sheet.stock_legacy_rgba_foreground = fixed_stock_interaction and prefs.text_metrics != null;
    if (fixed_stock_interaction and fixed_capture_attributes) if (prefs.text_metrics) |provider| {
        if (provider.font_zero_advance_64) |measure|
            sheet.font_zero = .{ .ctx = provider.ctx, .advance_64 = measure };
    };
    // This fixed Desktop Headless Shell profile has no expanding/retracting
    // browser chrome. Do not impute those sizes in other host configurations.
    const fixed_viewport_modes = authenticated_archive and prefs.scroll_behavior == .static_fixed_offset and
        prefs.authored_container_generation == null;
    // An opted-in static, unscrolled authored headless frame has the
    // same small viewport as its ordinary viewport. It is only used by
    // cqw fallback here; arbitrary future chrome is not measured.
    const fixed_viewport_for_margin = candidate != null and fixed_stock_interaction and options.scroll_y == 0;
    sheet.font_viewport = if (fixed_viewport_modes)
        cascade.fixedFontViewport(options.width, options.height)
    else if (fixed_viewport_for_margin)
        .{ .width = options.width, .height = options.height, .small = .{ .width = options.width, .height = options.height } }
    else
        .{ .width = options.width, .height = options.height };
    sheet.color_scheme_options.preferred = switch (prefs.color) {
        .light => .light,
        .dark => .dark,
    };
    const trusted = prefs.text_metrics != null;
    const rtl_profile = trusted and receipt != null and prefs.body_geometry == .standards_block_fixture and
        prefs.authored_container_generation == null and !prefs.navigation_links and
        prefs.initial_focus == .unproved and !prefs.recovered_static_xhtml and prefs.scroll_behavior == .reject;
    var unproved_direction = false;
    var explicit_rtl_attribute = false;
    if (prefs.body_geometry == .standards_block_fixture) {
        // Complex bidi metadata remains outside this path. A simple
        // explicit RTL context gets separate computed-style and text proof.
        for (indexes) |entry| if (entry.element) |element| {
            if (isAny(element.tag, &.{ "bdi", "bdo" })) unproved_direction = true;
            for (element.attributes) |attr| {
                if (!dom.eq(attr.name, "dir")) continue;
                explicit_rtl_attribute = explicit_rtl_attribute or dom.eq(attr.value, "rtl");
                if (!dom.eq(attr.value, "ltr") and (!rtl_profile or !dom.eq(attr.value, "rtl") or
                    (!normalBlockTag(element.tag) and !isAny(element.tag, &.{ "html", "body", "p" }))))
                    unproved_direction = true;
            }
        };
    }
    if (trusted and unproved_direction) return error.UnsupportedTextDirection;
    var variable_storage: std.heap.ArenaAllocator = .init(allocator);
    defer variable_storage.deinit();

    const next = try allocator.create(Frame);
    defer allocator.destroy(next);
    next.* = .{};
    if (receipt) |trace| next.certification = trace.*;
    var container_stage: ?stages.Stage = if (candidate) |compiled| initialized: {
        if (implied_shell != .none and compiled.original_guard_candidates != 0) return error.UnprovenContainerFrame;
        break :initialized try stages.Stage.init(&compiled, container_source.?, sheet, prefs.authored_container_generation.?);
    } else null;
    if (container_stage == null and receipt != null and prefs.body_geometry == .standards_block_fixture and prefs.text_metrics != null and
        try standaloneTable(allocator, doc, indexes, sheet, implied_shell, variable_storage.allocator(), options, prefs.text_metrics.?, loaded_ahem, attrs != null, prefs.html_character_reference, prefs.reference_runtime == .chromium_158_linux_headless_stock, next))
    {
        out.* = next.*;
        return;
    }
    // Document-owned bounded storage avoids scaling the process stack with the style record.
    const plans = try allocator.create([layout.max_blocks]Plan);
    defer allocator.destroy(plans);
    var isolation_hosts: [16]usize = undefined;
    var isolation_host_count: usize = 0;
    var fixed_subtree_node: ?usize = null;
    const states = try allocator.alloc(State, doc.nodes.len);
    defer allocator.free(states);
    const standards_body = prefs.body_geometry == .standards_block_fixture;
    const fixed_author_control_scope = attrs == null and receipt != null and standards_body and initialFocusAbsent(prefs, source);
    var body_flow: ?BodyFlow = null;
    var body_index: ?usize = null;
    var body_seen = implied_shell == .html_and_body;
    var root_background: ?cascade.Color = null;
    var detached_root: ?struct { index: usize, style: cascade.Style } = null;
    var root_viewport_overflow_visible = true;
    var body_background: ?cascade.Color = null;
    // Contiguous inline siblings share one anonymous body-level layout
    // block, including text nodes split by comments or inline elements.
    var anonymous_body: ?usize = null;
    var fragment_state: State = .{};
    if (implied_shell != .none) {
        const html_style = try sheet.computeResolvedWithScratch(fragment_html, &.{}, null, .{}, variable_storage.allocator(), allocator);
        fragment_state.computed = if (implied_shell == .html_and_body)
            try sheet.computeResolvedWithScratch(fragment_body, &.{fragment_html}, null, html_style, variable_storage.allocator(), allocator)
        else
            html_style;
        if (container_stage != null and (sizeContainer(html_style.style) or sizeContainer(fragment_state.computed.style) or
            unresolvedContainerHeight(html_style.style) or unresolvedContainerHeight(fragment_state.computed.style))) return error.UnprovenContainerFrame;
        if (html_style.style.display != .none) {
            if (html_style.style.isolation == .isolate or
                (fragment_state.computed.style.display != .none and fragment_state.computed.style.isolation == .isolate))
                return error.UnsupportedIsolationScope;
            if (clipTag(html_style.style.clip_path) == .empty_border_box or
                (fragment_state.computed.style.display != .none and clipTag(fragment_state.computed.style.clip_path) == .empty_border_box))
                return error.UnsupportedClipPathGeometry;
            if (html_style.style.text_overflow == .ellipsis or
                (fragment_state.computed.style.display != .none and fragment_state.computed.style.text_overflow == .ellipsis))
                return error.UnsupportedTextOverflowScope;
            if (html_style.style.appearance != null or
                (fragment_state.computed.style.display != .none and fragment_state.computed.style.appearance != null))
                return error.UnsupportedAuthorAppearanceScope;
            const root_generated = try observeGenerated(sheet, fragment_html, &.{}, html_style, allocator);
            if (root_generated.active()) return error.UnsupportedGeneratedBox;
            if (root_generated.first_letter != null) return error.UnsupportedFirstLetter;
            if (implied_shell == .html_and_body and fragment_state.computed.style.display != .none) {
                const body_generated = try observeGenerated(sheet, fragment_body, &.{fragment_html}, fragment_state.computed, allocator);
                if (body_generated.active()) return error.UnsupportedGeneratedBox;
                if (body_generated.first_letter != null) return error.UnsupportedFirstLetter;
            }
        }
        fragment_state.color = fragment_state.computed.style.color orelse html_style.style.color;
        const live_root = !standards_body or html_style.style.display != .none;
        if ((live_root and hasBackgroundImage(html_style.style)) or
            (!standards_body and !fragment_state.hidden and hasBackgroundImage(fragment_state.computed.style)))
            return error.UnsupportedBackgroundSvgScope;
        if (live_root) if (html_style.style.color_scheme) |scheme| {
            next.canvas_color = cascade.systemRgb(.canvas, scheme);
        };
        if (html_style.style.color_scheme) |scheme| fragment_state.ua_text_color = cascade.systemRgb(.canvas_text, scheme);
        fragment_state.ws = fragment_state.computed.style.white_space orelse html_style.style.white_space;
        fragment_state.hidden = html_style.style.display == .none or fragment_state.computed.style.display == .none;
        if (!fragment_state.hidden and (html_style.style.text_decoration_line == .underline or fragment_state.computed.style.text_decoration_line == .underline))
            return error.UnsupportedTextDecorationScope;
        fragment_state.computed.style.color = fragment_state.color;
        if (hiddenVisibility(fragment_state.computed.style) or hiddenVisibility(html_style.style))
            return error.UnsupportedVisibilityScope;
        fragment_state.computed.style.white_space = fragment_state.ws;
        if (standards_body) {
            if (live_root) {
                root_viewport_overflow_visible = stickyViewportVisible(html_style.style);
                root_background = try standardsRootBackground(html_style.style);
                if (root_background) |color| next.canvas_color = color;
            }
            if (implied_shell == .html_and_body and !fragment_state.hidden) {
                if (unproved_direction and complexMargin(fragment_state.computed.style)) return error.UnsupportedTextDirection;
                body_flow = try BodyFlow.fromStyle(fragment_state.computed.style, options.width);
                body_background = fragment_state.computed.style.background_color;
            }
        }
    }
    var count: usize = 0;
    var nested_table: ?NestedTable = null;
    var responsive_table: ?ResponsiveTable = null;
    var control_group: ?StaticControlGroup = null;
    var icon_control: ?CompoundIconControl = null;
    var fixed_rows: [4]RowStage = undefined;
    var inline_atom_rows: [8]*AtomicInlineStage = undefined;
    var inline_atom_count: usize = 0;
    var fixed_row_count: usize = 0;
    var generated_scopes: [cascade.max_ancestors]struct { index: usize, after: ?cascade.Style } = undefined;
    var generated_scope_count: usize = 0;
    for (doc.nodes, 0..) |node, i| {
        while (generated_scope_count != 0) {
            const scope = generated_scopes[generated_scope_count - 1];
            if (isDescendant(doc, i, scope.index)) break;
            if (scope.after) |style| try addGeneratedPlan(plans, &count, scope.index, true, style);
            generated_scope_count -= 1;
        }
        var state: State = if (node.parent) |p| states[p] else fragment_state;
        if (state.select_subtree) {
            state.select_label = null;
            states[i] = state;
            continue;
        }
        if (state.paint_clipped) {
            // A separate clipped paint path keeps the parser and selector
            // topology intact. Descendant controls are not inferred from
            // an empty clip, so only passive text leaves entered this path.
            states[i] = state;
            continue;
        }
        const flex_item = state.flex_parent; // Immediate item in a prepared layout group.
        const grid_parent = state.grid_parent;
        const grid_item = grid_parent != null;
        const admitted_flex_owner = state.admitted_flex_parent;
        state.flex_parent = false;
        state.admitted_flex_parent = null;
        state.grid_parent = null;
        if (standards_body and node.kind == .element and dom.eq(node.value, "body")) {
            if (body_seen or (node.parent != null and !dom.eq(doc.nodes[node.parent.?].value, "html")))
                return error.UnsupportedBodyGeometryDocument;
            body_seen = true;
            body_index = i;
        }
        if (!state.hidden and node.kind == .element) {
            const tag = node.value;
            if (receipt != null and attrs == null and dom.eq(tag, "template")) {
                // A stylesheet may override the UA's display:none on the
                // host. Its contents remain disconnected, but the resulting
                // visible host box is outside this bounded admission path.
                var generated: GeneratedBoxes = .{};
                const host = try compute(sheet, doc, indexes, i, state.computed, variable_storage.allocator(), allocator, implied_shell, &generated, if (container_stage) |*sizing| sizing else null);
                if ((host.style.display orelse .none) != .none or generated.active())
                    return blockDocumentScope(receipt.?);
            }
            const body_fallback = receipt != null and attrs == null and standards_body and !prefs.navigation_links and
                dom.eq(tag, "noscript") and node.parent != null and !dom.eq(doc.nodes[node.parent.?].value, "head");
            if (fixed_stock_interaction and dom.eq(tag, "canvas")) {
                // Canvas fallback is not an unconditional inert-element
                // shortcut. Styles or content that establish real paint or
                // layout keep this fixed frame uncertified.
                var generated: GeneratedBoxes = .{};
                const fallback = try compute(sheet, doc, indexes, i, state.computed, variable_storage.allocator(), allocator, implied_shell, &generated, if (container_stage) |*sizing| sizing else null);
                if (container_stage != null or flex_item or grid_item or !emptyCanvasFallback(doc, i, fallback.style, generated))
                    return error.UnsupportedCanvasFallbackScope;
                state.hidden = true;
            } else if ((!dom.eq(tag, "svg") and !body_fallback and inert(tag)) or isAny(tag, &.{ "head", "style" })) {
                state.hidden = true;
            } else {
                const node_attrs = indexes[i].attrs;
                const element = indexes[i].element.?;
                // Used display:none removes the flex item and its paint,
                // never its authored selector ancestry or sibling topology.
                if (flex_item and !grid_item and container_stage == null and standards_body and receipt != null and
                    prefs.scroll_behavior == .static_fixed_offset and prefs.reference_runtime == .chromium_158_linux_headless_stock and
                    state.computed.style.display == .flex and state.computed.style.position == .sticky)
                {
                    if (try fixedChildDisplay(sheet, doc, indexes, i, implied_shell, state.computed, allocator) == .none) {
                        state.hidden = true;
                        states[i] = state;
                        continue;
                    }
                }
                const lang = languageAttribute(element, prefs.recovered_static_xhtml);
                if (lang) |local| {
                    state.turkic_case = turkicLanguage(local);
                    const primary = local[0 .. std.mem.indexOfScalar(u8, local, '-') orelse local.len];
                    state.latin_title_case = local.len == 0 or dom.eq(primary, "en");
                    state.english_default_latin = englishDefaultLatin(local);
                }
                for (element.attributes) |attr| {
                    if (dom.eq(attr.name, "xml:lang")) state.english_default_latin = false;
                }
                var generated: GeneratedBoxes = .{};
                var computed = try compute(sheet, doc, indexes, i, state.computed, variable_storage.allocator(), allocator, implied_shell, &generated, if (container_stage) |*sizing| sizing else null);
                if (computed.style.backdrop_filter) |filter| if (filter != .none and computed.style.display != .none) {
                    // This first carrier is a sole, direct-body, text-only
                    // formatting root. It cannot stratify descendants or
                    // compete with siblings, so its mandatory stacking
                    // context and containing block have no layout side effects.
                    const fs = computed.style;
                    if (!fixed_stock_interaction or next.backdrop != null or
                        state.owner != null or !isDirectBodyChild(doc, i, body_index) or !dom.eq(tag, "div") or
                        fs.display != .block or (fs.position orelse .static) != .static or
                        fs.z_index != null or fs.isolation != null or (fs.opacity orelse 1) != 1 or
                        hasTranslation(fs) or fs.hasCornerPaint() or fs.clip != null or fs.clip_path != null or
                        fs.box_shadow != null or (fs.outline_style orelse .none) != .none or generated.active() or
                        generated.first_letter != null or generated_scope_count != 0 or container_stage != null)
                        return error.UnsupportedBackdropFilterStructure;
                    for (doc.nodes[i + 1 ..]) |child| {
                        if (child.parent != null and child.parent.? == i and child.kind == .element)
                            return error.UnsupportedBackdropFilterStructure;
                    }
                    next.backdrop = .{ .owner = @intCast(i + 1), .filter = filter };
                };
                if (computed.style.box_shadow) |shadow| {
                    if (shadow == .exterior and !shadow.exterior.exactRasterSubset() and computed.style.display != .none)
                        return error.UnsupportedExteriorShadowScope;
                }
                if (computed.style.cursor != null and (prefs.scroll_behavior != .static_fixed_offset or !prefs.noCursorPaint() or container_stage != null))
                    return error.UncertifiedStylesheet;
                // justify-self does not apply to flex items. Retain
                // the computed author property, without affecting real flex
                // layout or the shorthand's independent align-items winner.
                if (computed.style.justify_items != null and computed.style.display != .grid and computed.style.display != .none and
                    computed.style.display != .flex and computed.style.display != .inline_flex)
                    return error.UnsupportedGridScope;
                if (computed.style.pointer_events != null and (!fixed_stock_interaction or container_stage != null))
                    return error.UnsupportedPointerEventsScope;
                if (state.owner) |owner| {
                    const acting = plans[owner].block or plans[owner].navigation_href != null;
                    if (acting and (computed.style.pointer_events orelse .auto) != (plans[owner].style.pointer_events orelse .auto))
                        return error.UnsupportedPointerEventsFragment;
                }
                const direct_body_inline = trusted and standards_body and isDirectBodyChild(doc, i, body_index) and
                    isAny(tag, &.{ "span", "b", "strong", "br" });
                const relative_bold = trusted and standards_body and isAny(tag, &.{ "b", "strong" }) and
                    (state.owner != null or direct_body_inline);
                if (relative_bold and !computed.font_weight_authored and computed.style.display != .none and !node_attrs.hidden) {
                    // UA bolder for normal-weight spans only. Other relative
                    // weights need additional registered-face proofs.
                    if (weightFor(state.computed) != 400) return error.UnsupportedTrustedTypographyElement;
                    computed.style.font_weight = 700;
                }
                const parent_ua_text = state.ua_text_color;
                var style = computed.style;
                if (style.isolation == .isolate and !node_attrs.hidden and style.display != .none) {
                    if (container_stage != null or !fixed_stock_interaction or !standards_body or isolation_host_count == isolation_hosts.len)
                        return error.UnsupportedIsolationScope;
                    isolation_hosts[isolation_host_count] = i;
                    isolation_host_count += 1;
                }
                const contain_active = if (style.contain) |c| c.active() else false;
                const live_box = style.display != .none and !node_attrs.hidden;
                const auto_visibility = live_box and style.content_visibility == .auto;
                if (live_box and style.content_visibility == .hidden) return error.UnsupportedContentVisibilityScope;
                const paint_containment = live_box and (auto_visibility or (contain_active and style.contain.?.content()));
                if (live_box and (contain_active or auto_visibility)) {
                    const pad = paddingFor(style, options.padding) orelse layout.Insets{
                        .top = options.padding,
                        .right = options.padding,
                        .bottom = options.padding,
                        .left = options.padding,
                    };
                    if (!paint_containment or !fixed_stock_interaction or container_stage != null or
                        !dom.eq(tag, "div") or !isDirectBodyChild(doc, i, body_index) or state.owner != null or
                        (!auto_visibility and style.height == null) or
                        (style.height != null and style.height.? != .px and !(auto_visibility and style.height.? == .auto)) or
                        style.width == null or style.width.? != .px or
                        (style.display != null and style.display != .block) or (style.position orelse .static) != .static or
                        style.min_height != null or style.max_height != null or style.min_width != null or style.max_width != null or
                        hasPhysicalBorder(style) or style.hasCornerPaint() or !std.meta.eql(pad, layout.Insets{}) or
                        (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
                        style.z_index != null or style.outline_style != null or style.box_shadow != null or hasBackgroundImage(style) or
                        (style.filter != null and style.filter != .none) or
                        (auto_visibility and (options.scroll_y != 0 or contain_active)))
                        return error.UnsupportedContainmentScope;
                }
                // Anchor scrolling, history restores, focus and Scroll Snap
                // are not reinterpreted as normal flow. The authenticated
                // capture is a fragmentless, scripts-off initial frame.
                if ((style.scroll_margin_top orelse 0) != 0 and
                    (!authenticated_archive or !fixed_stock_interaction or options.scroll_y != 0 or container_stage != null))
                    return error.UnsupportedScrollMarginScope;
                if (hiddenVisibility(style) and isAny(tag, &.{ "html", "body", "table", "thead", "tfoot", "tbody", "tr", "col", "colgroup", "td", "th", "ruby", "rt", "rp", "svg" }))
                    return error.UnsupportedVisibilityScope;
                if (style.visibility == .collapse and state.flex_parent) return error.UnsupportedVisibilityScope;
                if (hiddenVisibility(style) and (generated.active() or generated.first_letter != null or isAny(tag, &.{ "input", "button" })))
                    return error.UnsupportedVisibilityScope;
                if (style.position == .fixed and fixed_stock_interaction and options.scroll_y == 0 and
                    state.owner == null and isDirectBodyChild(doc, i, body_index) and !node_attrs.hidden and
                    style.display != .none and !generated.active() and generated.first_letter == null)
                {
                    if (try stockIntrinsicRow(proof_storage.allocator(), allocator, doc, indexes, sheet, implied_shell, i, computed, options)) |row| {
                        if (fixed_row_count == fixed_rows.len) return error.InputLimit;
                        fixed_rows[fixed_row_count] = row;
                        fixed_row_count += 1;
                        state.paint_clipped = true;
                        states[i] = state;
                        continue;
                    }
                }
                const empty_clip_path = clipTag(style.clip_path) == .empty_border_box;
                if (empty_clip_path and !node_attrs.hidden and style.display != .none and
                    (!fixed_stock_interaction or (style.position orelse cascade.Position.static) != .absolute))
                    return error.UnsupportedClipPathGeometry;
                if ((style.clip == .empty_rect or empty_clip_path) and (style.position orelse cascade.Position.static).outOfFlow() and !node_attrs.hidden and style.display != .none) {
                    if (!passiveEmptyClip(style, tag, fixed_stock_interaction, authenticated_archive) or generated.active() or
                        generated.first_letter != null or container_stage != null)
                        return error.UnsupportedClipGeometry;
                    for (element.attributes) |attribute|
                        if (dom.eq(attribute.name, "tabindex") or dom.eq(attribute.name, "contenteditable") or dom.eq(attribute.name, "role"))
                            return error.UnsupportedClipInteraction;
                    var j = i + 1;
                    while (j < doc.nodes.len and doc.nodes[j].parent == @as(u16, @intCast(i))) : (j += 1) {
                        if (doc.nodes[j].kind == .element) return error.UnsupportedClipDescendant;
                    }
                    if (state.owner) |owner| {
                        if (plans[owner].block or plans[owner].navigation_href != null) {
                            const parent = node.parent orelse return error.UnsupportedClippedActionLabel;
                            if (plans[owner].id != parent + 1) return error.UnsupportedClippedActionLabel;
                            const attrs_for_action = indexes[parent].element.?.attributes;
                            var authored_name: ?[]const u8 = null;
                            for (attrs_for_action) |attribute| {
                                if (dom.eq(attribute.name, "aria-labelledby")) return error.UnsupportedClippedActionLabel;
                                if (dom.eq(attribute.name, "aria-label")) authored_name = attribute.value;
                            }
                            plans[owner].clipped_action_name = authored_name orelse return error.UnsupportedClippedActionLabel;
                        }
                    }
                    state.paint_clipped = true;
                    state.computed = computed;
                    states[i] = state;
                    continue;
                }
                const measured_parent = if (container_stage) |*sizing| host: {
                    const raw_parent = node.parent orelse break :host null;
                    const owner = state.owner orelse break :host null;
                    const candidate_host = sizing.sourceHost(raw_parent) orelse break :host null;
                    if (candidate_host.width.flow_index != owner or plans[owner].style.width == null or
                        plans[owner].style.width.? != .px) break :host null;
                    break :host candidate_host;
                } else null;
                if (sizeContainer(style) and (container_stage == null or node_attrs.hidden or
                    (style.display != .block and !(style.container_type == .size and style.display == null)) or
                    !normalBlockTag(tag) or (!isDirectBodyChild(doc, i, body_index) and measured_parent == null) or grid_item or flex_item or
                    (style.position orelse .static) != .static or (style.float orelse .none) != .none or
                    (style.clear orelse .none) != .none or style.hasColumns() or hasTranslation(style) or
                    (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
                    preferredAspectRatio(style) != null or (style.opacity orelse 1) != 1 or unproved_direction))
                    return error.UnprovenContainerFrame;
                if (hasBackgroundImage(style) and !node_attrs.hidden and !state.hidden and style.display != .none and
                    (dom.eq(tag, "html") or dom.eq(tag, "body"))) return error.UnsupportedBackgroundSvgScope;
                if (responsive_table) |*table| if (i == table.source) {
                    if (state.owner != table.plan or state.hidden or node_attrs.hidden or style.display != null or
                        style.border_collapse != .collapse or !state.english_default_latin or
                        generated.active() or generated.first_letter != null or hiddenVisibility(style))
                        return error.UnsupportedResponsiveTableScope;
                    table.computed = computed;
                    state.paint_clipped = true;
                    states[i] = state;
                    continue;
                };
                if (dom.eq(tag, "table") and !node_attrs.hidden and style.display != .none and
                    standards_body and trusted and receipt != null and container_stage == null and
                    prefs.reference_runtime == .chromium_158_linux_headless_stock and options.scroll_y == 0 and
                    !flex_item and grid_parent == null and !state.within_flex_item and
                    !generated.active() and generated.first_letter == null and !unproved_direction)
                {
                    const parent_index = state.owner orelse return error.UnsupportedTableStyle;
                    const enclosing = plans[parent_index];
                    const parent = node.parent orelse return error.UnsupportedTableStyle;
                    if (enclosing.id != @as(u32, parent) + 1 or nested_table != null or
                        style.border_collapse != .collapse or style.margin_bottom != null or
                        (enclosing.style.display != null and enclosing.style.display != .block) or
                        style.display != null or hiddenVisibility(style) or
                        !normalBlockTag(doc.nodes[parent].value)) return error.UnsupportedTableStyle;
                    const local_width = try NestedTable.width(enclosing);
                    var local = options;
                    local.width = local_width;
                    local.outer = 0;
                    local.padding = 0;
                    local.gap = 0;
                    const picture = try proof_storage.allocator().create(Frame);
                    picture.* = .{};
                    picture.fallback_text_color = .{ .r = 0, .g = 0, .b = 0 };
                    if (!try composeStaticTable(allocator, doc, indexes, sheet, implied_shell, variable_storage.allocator(), local, prefs.text_metrics.?, loaded_ahem, attrs != null, prefs.html_character_reference, true, picture, @intCast(i), computed, 0, 0, 0, 0, null))
                        return error.UnsupportedTableStyle;
                    if (picture.result.document_height == 0 or picture.result.document_height_64 != null)
                        return error.UnsupportedTablePaintPrecision;
                    const table_owner = try addPlan(plans, &count, i, state, false, .{
                        .height = .{ .px = picture.result.document_height },
                    });
                    plans[table_owner].flow_parent = parent_index;
                    nested_table = .{ .plan = table_owner, .parent = parent_index, .picture = picture, .width_px = local_width };
                    state.paint_clipped = true;
                    states[i] = state;
                    continue;
                }
                if (style.border_collapse != null and !node_attrs.hidden and style.display != .none) return error.UnsupportedTableStyle;
                // Visible scripting-disabled noscript is not inert. Admit its
                // actual author-specified block only in ordinary body flow.
                // A default inline containing block children requires inline
                // fragmentation; do not flatten it or silently drop its text.
                if (body_fallback and style.display != .none and
                    (style.display != .block or state.owner != null or flex_item or grid_item or
                        !isDirectBodyChild(doc, i, body_index) or generated.active() or
                        generated.first_letter != null or (style.position orelse .static) != .static or
                        (style.float orelse .none) != .none or (style.clear orelse .none) != .none or
                        hasTranslation(style) or style.hasColumns() or (style.opacity orelse 1) != 1))
                    return blockNamedDocumentScope(receipt.?, "NoscriptFallbackDisplayUnproven");
                // Head/body metadata participates in resource loading and
                // selectors, but is not a UA-visible layout child. Refuse an
                // authored attempt to display it rather than assuming no box.
                if (isAny(tag, &.{ "link", "meta", "base" })) {
                    if (style.display != null and style.display != .none) return error.UnsupportedMetadataDisplay;
                    state.hidden = true;
                    states[i] = state;
                    continue;
                }
                const button = dom.eq(tag, "button");
                const select = dom.eq(tag, "select");
                const closed_select = select and fixed_stock_interaction and standards_body and
                    !prefs.navigation_links and trusted and container_stage == null and !unproved_direction and
                    !element.disabled and !flex_item and !grid_item and !state.within_flex_item and
                    !generated.active() and generated.first_letter == null and generated_scope_count == 0 and
                    closedSelectPaintProven(computed, style);
                if (select and node_attrs.hidden and style.display != .none and style.display != null)
                    return error.UnsupportedClosedSelectHiddenOverride;
                const horizontal_rule = standards_body and dom.eq(tag, "hr");
                state.hidden = node_attrs.hidden or style.display == .none;
                const empty_element = i + 1 == doc.nodes.len or doc.nodes[i + 1].parent != @as(u16, @intCast(i));
                // Only an empty, completely styled button under the same
                // measured query owner can join this block path.
                // This is paint/action geometry, not nested form behavior.
                const container_button = scoped: {
                    if (!button or !fixed_author_control_scope or !empty_element or !ordinaryExplicitButton(indexes[i].element.?.attributes) or
                        generated.active() or generated.first_letter != null or style.appearance != .none or style.box_sizing == null or
                        paddingPixels(style.padding_top) == null or paddingPixels(style.padding_right) == null or
                        paddingPixels(style.padding_bottom) == null or paddingPixels(style.padding_left) == null or
                        !authorButtonPaintProven(style, tag, true))
                        break :scoped false;
                    const sizing = if (container_stage) |*active| active else break :scoped false;
                    const parent = node.parent orelse break :scoped false;
                    const host = sizing.sourceHost(parent) orelse break :scoped false;
                    const owner = state.owner orelse break :scoped false;
                    break :scoped host.width.flow_index == owner;
                };
                if (button and !state.hidden and fixed_stock_interaction and trusted and flex_item and !grid_item and
                    state.owner == null and !prefs.navigation_links and if (admitted_flex_owner) |parent| plans[parent].max_content_toolbar else false)
                {
                    if (try CompoundIconControl.stage(proof_storage.allocator(), allocator, doc, indexes, sheet, implied_shell, i, computed, generated, prefs.text_metrics.?)) |staged| {
                        if (icon_control != null) return error.UnsupportedCompoundButton;
                        style.display = .block;
                        style.appearance = null;
                        style.vertical_align = null;
                        style.borders = null;
                        style.border_width = null;
                        style.border_color = null;
                        style.background_color = null;
                        style.padding_top = null;
                        style.padding_right = null;
                        style.padding_bottom = null;
                        style.padding_left = null;
                        style.border_top_left_radius = null;
                        style.border_top_right_radius = null;
                        style.border_bottom_right_radius = null;
                        style.border_bottom_left_radius = null;
                        const owner = try addPlan(plans, &count, i, state, false, style);
                        plans[owner].flex_item = true;
                        plans[owner].admitted_flex_owner = admitted_flex_owner;
                        icon_control = staged;
                        icon_control.?.owner = owner;
                        state.paint_clipped = true;
                        states[i] = state;
                        continue;
                    }
                }
                const author_custom_button = button and !state.hidden and !element.disabled and
                    fixed_stock_interaction and fixed_author_control_scope and !prefs.navigation_links and !flex_item and !grid_item and
                    !generated.active() and generated.first_letter == null and
                    stockAuthorButtonSurface(style, indexes[i].element.?.attributes) and
                    (style.position == .absolute or ((style.position orelse .static) == .static and style.display == .block and
                        isDirectBodyChild(doc, i, body_index) and
                        (style.text_indent orelse 0) < 0 and style.overflow_x == .hidden and style.overflow_y == .hidden));
                if (author_custom_button) {
                    // Both stock automatic appearance and the unthemed
                    // author-painted HTML button use the UA border-box default.
                    if (style.box_sizing == null) style.box_sizing = .border_box;
                }
                if (style.appearance != null and style.display != .none and !closed_select and !author_custom_button) {
                    if (node_attrs.hidden or !authorButtonPaintProven(style, tag, fixed_author_control_scope and empty_element and
                        (container_button or isDirectBodyChild(doc, i, body_index)) and !generated.active() and generated.first_letter == null))
                        return error.UnsupportedAuthorAppearanceScope;
                }
                if (style.color_scheme) |scheme| {
                    if (dom.eq(tag, "html") and node.parent == null and (!standards_body or !state.hidden)) {
                        next.canvas_color = cascade.systemRgb(.canvas, scheme);
                        state.ua_text_color = cascade.systemRgb(.canvas_text, scheme);
                    }
                    if (button and style.background_color == null)
                        style.background_color = cascade.systemRgb(.button_face, scheme);
                }
                if (standards_body and dom.eq(tag, "html")) {
                    if (node.parent != null) return error.UnsupportedBodyGeometryDocument;
                    if (!state.hidden) {
                        root_viewport_overflow_visible = stickyViewportVisible(style);
                        if ((style.position orelse cascade.Position.static).outOfFlow()) {
                            // The root's background paints the canvas,
                            // independently of its own out-of-flow border
                            // box. This phase only handles an empty root
                            // document in the initial static frame.
                            if (receipt == null or options.scroll_y != 0 or prefs.navigation_links or
                                !root_viewport_overflow_visible or hasTranslation(style) or
                                (style.opacity orelse 1) != 1 or style.hasCornerPaint() or style.hasColumns() or
                                (style.display != null and style.display != .block) or style.direction == .rtl or
                                style.width == null or style.width.? != .px or style.height == null or style.height.? != .px or
                                style.z_index != null or (style.float orelse .none) != .none or
                                generated.active() or generated.first_letter != null)
                                return error.UnsupportedPositionContainingBlock;
                            if (style.background_color) |color| {
                                if (color.a != 255 and color.a != 0) return error.UnsupportedAlphaColor;
                                if (color.a != 0) root_background = color;
                            }
                            var placed = style;
                            placed.background_color = null;
                            if (isAutoPositionInset(placed.left) and isAutoPositionInset(placed.right)) placed.left = .{ .px = 0 };
                            if (isAutoPositionInset(placed.top) and isAutoPositionInset(placed.bottom)) placed.top = .{ .px = 0 };
                            detached_root = .{ .index = i, .style = placed };
                            if (root_background) |color| next.canvas_color = color;
                            state.color = style.color orelse state.color;
                            state.ws = style.white_space orelse state.ws;
                            state.computed = computed;
                            state.computed.style.color = state.color;
                            state.computed.style.white_space = state.ws;
                            states[i] = state;
                            continue;
                        } else root_background = try standardsRootBackground(style);
                        if (root_background) |color| next.canvas_color = color;
                    }
                }
                if (!state.hidden) {
                    if (style.display == .inline_flex and fixed_stock_interaction and trusted and
                        flex_item and !grid_item and state.owner == null and
                        (!state.within_flex_item or if (admitted_flex_owner) |parent| plans[parent].max_content_toolbar else false) and
                        !prefs.navigation_links and !generated.active() and generated.first_letter == null)
                    {
                        if (try StaticControlGroup.candidate(proof_storage.allocator(), allocator, doc, indexes, sheet, implied_shell, i, computed, prefs.text_metrics.?)) |measured| {
                            if (control_group != null) return error.UnsupportedControlGroup;
                            // As a flex item this box blockifies, but its own
                            // measured compound's internal DOM is kept intact.
                            style.display = .block;
                            style.position = null;
                            style.vertical_align = null;
                            style.border_top_left_radius = null;
                            style.border_top_right_radius = null;
                            style.border_bottom_left_radius = null;
                            style.border_bottom_right_radius = null;
                            const owner = try addPlan(plans, &count, i, state, false, style);
                            plans[owner].flex_item = true;
                            plans[owner].admitted_flex_owner = admitted_flex_owner;
                            control_group = measured;
                            control_group.?.owner = owner;
                            state.paint_clipped = true;
                            states[i] = state;
                            continue;
                        }
                    }
                    if (style.display == .inline_flex) {
                        const parent_align = state.computed.style.text_align orelse .start;
                        // A single top-aligned inline flex item with a zero
                        // parent strut has the same principal border-box
                        // position as the bounded ordinary flex compositor.
                        // No neighboring inline content or flex blockification
                        // is inferred in this isolated line projection.
                        const body = body_index orelse return error.UnsupportedInlineFlexScope;
                        const parent_leading = state.computed.style.line_height orelse return error.UnsupportedInlineFlexScope;
                        const leading = parent_leading.used(state.computed.font_px) catch
                            return error.UnsupportedInlineFlexScope;
                        if (!fixed_stock_interaction or !isDirectBodyChild(doc, i, body) or
                            state.owner != null or flex_item or (style.vertical_align orelse .baseline) != .top or style.width == null or style.width.? != .px or
                            (style.position orelse .static) != .static or (style.float orelse .none) != .none or
                            hasVerticalMargin(style) or complexMargin(style) or
                            (parent_align != .start and parent_align != .left) or leading != .px or leading.px != 0)
                            return error.UnsupportedInlineFlexScope;
                        for (doc.nodes, 0..) |sibling, j| {
                            if (j == i or sibling.parent != @as(u16, @intCast(body))) continue;
                            if (sibling.kind != .text or dom.trim(sibling.value).len != 0)
                                return error.UnsupportedInlineFlexScope;
                        }
                        style.display = .flex;
                        style.vertical_align = null;
                    }
                    if (stretchFor(style).any() and (!standards_body or flex_item or state.within_flex_item or
                        !(normalBlockTag(tag) or dom.eq(tag, "p")) or
                        (style.display != null and style.display != .block) or
                        (style.position orelse .static) == .relative or
                        (style.float orelse .none) != .none or (style.clear orelse .none) != .none or
                        preferredAspectRatio(style) != null or style.hasColumns() or hasTranslation(style)))
                        return error.UnsupportedStretchScope;
                    var terminal_block_height_64: ?u32 = null;
                    if (style.height != null and style.height.? == .fractional_px) {
                        if (!standards_body or flex_item or state.within_flex_item or
                            positionForHeightProjection(style) or !(normalBlockTag(tag) or dom.eq(tag, "p"))) return error.UnsupportedFractionalGeometry;
                        const n = style.height.?.fractional_px;
                        const scaled = n * layout.subpixels_per_px;
                        // This narrowly adds one transparent, terminal
                        // in-flow sizing contributor. It cannot produce
                        // fractional ink or move later paint into it.
                        const tail_is_inert = for (doc.nodes[i + 1 ..]) |after| {
                            if (after.kind != .text or dom.trim(after.value).len != 0) break false;
                        } else true;
                        if (prefs.plain_root_programmatic and dom.eq(tag, "div") and !grid_item and
                            state.owner == null and isDirectBodyChild(doc, i, body_index) and tail_is_inert and
                            !generated.active() and generated.first_letter == null and generated_scope_count == 0 and
                            !hiddenVisibility(style) and (style.opacity orelse 1) == 1 and
                            style.min_height == null and style.max_height == null and style.z_index == null and
                            !hasPhysicalBorder(style) and !style.hasCornerPaint() and !hasBackgroundImage(style) and
                            style.background_color == null and style.outline_style == null and style.box_shadow == null and
                            std.meta.eql(paddingFor(style, 0), @as(?layout.Insets, null)) and zeroRowMargins(style) and
                            (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible and
                            (style.filter orelse .none) == .none and style.clip == null and style.clip_path == null and
                            std.math.isFinite(scaled) and scaled > 0 and
                            scaled <= layout.max_viewport_axis * layout.subpixels_per_px and scaled == @floor(scaled))
                        {
                            terminal_block_height_64 = @intFromFloat(scaled);
                            style.height = null;
                        } else {
                            const used_height = try projectBlockHeight(n, style.min_height, style.max_height);
                            style.height = .{ .px = used_height };
                        }
                    }
                    const fixed_graphic_anchor: ?usize = draw: {
                        if (fixed_subtree_node == null or !fixed_stock_interaction or !trusted or !standards_body or
                            prefs.navigation_links or !flex_item or grid_item or !dom.eq(tag, "a") or
                            node_attrs.href == null or node_attrs.duplicate_href or generated.active() or
                            generated.first_letter != null or generated_scope_count != 0 or
                            style.text_decoration_line != .none or (style.position orelse .static) != .static or
                            (style.display != null and style.display != .block and style.display != .inline_box) or
                            hasBoxStyle(style) or !fixedSubtreeStyle(style) or !zeroRowMargins(style) or
                            (style.flex_basis orelse .auto) != .auto or (style.flex_grow orelse 0) != 0)
                            break :draw null;
                        const holder = plans[admitted_flex_owner orelse break :draw null];
                        if (!holder.fixed_intrinsic_flex or node.parent == null or holder.id != node.parent.? + 1)
                            break :draw null;
                        // A text-free link does not need a UA link glyph
                        // style. Child paint still requires independent CSS
                        // color and exact block replaced sizing below.
                        break :draw soleInlineGraphicChild(doc, i, "svg");
                    };
                    const only_inline_svg: ?usize = icon: {
                        if (!fixed_stock_interaction or !trusted or !standards_body or prefs.navigation_links or
                            !flex_item or grid_item or !dom.eq(tag, "a") or node_attrs.href == null or node_attrs.duplicate_href or
                            generated.active() or generated_scope_count != 0 or style.color == null or
                            (style.white_space orelse .normal) != .normal or (style.direction orelse .ltr) != .ltr or
                            (style.display != null and style.display != .block and style.display != .inline_box) or
                            (style.position orelse .static) != .static or hasBoxStyle(style) or !zeroRowMargins(style) or
                            (style.text_align orelse .start) != .start or style.width != null or style.height != null)
                            break :icon null;
                        const holder = plans[admitted_flex_owner orelse break :icon null];
                        if (!holder.flex_item or holder.flex_row == null or holder.flex_row.?.direction != .row or
                            holder.flex_row.?.justify != .space_between)
                            break :icon null;
                        break :icon soleInlineGraphicChild(doc, i, "svg");
                    };
                    const sole_replaced_image: ?usize = img: {
                        if (prefs.offline_images == null or !fixed_stock_interaction or !trusted or !standards_body or prefs.navigation_links or
                            !flex_item or grid_item or !dom.eq(tag, "a") or node_attrs.href == null or node_attrs.duplicate_href or
                            generated.active() or generated_scope_count != 0 or style.color == null or
                            (style.white_space orelse .normal) != .normal or (style.direction orelse .ltr) != .ltr or
                            (style.display != null and style.display != .block and style.display != .inline_box and style.display != .inline_block) or
                            (style.position orelse .static) != .static or hasBoxStyle(style) or !zeroRowMargins(style) or
                            (style.text_align orelse .start) != .start or style.width != null or style.height != null)
                            break :img null;
                        const holder = plans[admitted_flex_owner orelse break :img null];
                        const row = holder.flex_row orelse break :img null;
                        // Center/balanced packing of odd LayoutUnits has
                        // a distinct half-unit rounding rule in Blink.
                        if (row.direction != .row or row.wrap or (row.justify != .start and row.justify != .space_between))
                            break :img null;
                        break :img soleInlineGraphicChild(doc, i, "img");
                    };
                    const sole_inline_picture = fixed_graphic_anchor orelse only_inline_svg orelse sole_replaced_image;
                    if (sole_replaced_image != null) style.display = .block;
                    const inline_underline_anchor = inline_underline: {
                        if (style.text_decoration_line != .underline or !trusted or !standards_body or receipt == null or
                            prefs.navigation_links or !dom.eq(tag, "a") or hasBoxStyle(style) or generated.active() or
                            (style.display != null and style.display != .inline_box) or
                            (style.opacity orelse 1) != 1 or hiddenVisibility(style) or style.direction == .rtl)
                            break :inline_underline false;
                        const owner = state.owner orelse break :inline_underline false;
                        const host = &plans[owner];
                        if (host.generated or host.block or host.inline_underline_anchor != null or
                            host.style.text_decoration_line == .underline or host.style.direction == .rtl or
                            host.navigation_href != null or host.first_letter != null or
                            (host.style.text_align orelse .start) == .justify or
                            i + 1 >= doc.nodes.len or doc.nodes[i + 1].kind != .text or
                            doc.nodes[i + 1].parent != @as(u16, @intCast(i)) or
                            (i + 2 < doc.nodes.len and doc.nodes[i + 2].parent == @as(u16, @intCast(i))))
                            break :inline_underline false;
                        host.inline_underline_anchor = @intCast(i);
                        break :inline_underline true;
                    };
                    if (style.text_decoration_line == .underline and !inline_underline_anchor and sole_inline_picture == null and (!trusted or !standards_body or
                        !isAny(tag, &.{ "p", "div", "h1", "h2", "h3", "h4", "h5", "h6" })))
                        return error.UnsupportedTextDecorationScope;
                    if (state.owner) |owner| {
                        if ((plans[owner].style.text_decoration_line == .underline and plans[owner].inline_svg_child != i) or
                            (style.text_decoration_line == .underline and !inline_underline_anchor))
                            return error.UnsupportedTextDecorationScope;
                    }
                    const opacity = style.opacity orelse 1;
                    const inline_grid = style.display == .inline_grid;
                    const blockified_inline_grid = inline_grid and grid_item;
                    if (inline_grid) {
                        const child = i + 1;
                        if (!fixed_stock_interaction or !trusted or !standards_body or prefs.navigation_links or
                            container_stage != null or generated.active() or generated.first_letter != null or
                            generated_scope_count != 0 or !isAny(tag, &.{ "span", "label", "div" }) or
                            !simpleInlineGridStyle(style) or child >= doc.nodes.len or doc.nodes[child].parent != @as(?u16, @intCast(i)) or
                            doc.nodes[child].kind != .text or dom.trim(doc.nodes[child].value).len == 0 or
                            (child + 1 < doc.nodes.len and doc.nodes[child + 1].parent == @as(?u16, @intCast(i))))
                            return error.UnsupportedInlineGridScope;
                        if (blockified_inline_grid) {
                            // Grid items blockify by CSS Display. With one
                            // anonymous text item and only implicit auto
                            // tracks, its text formatting is unchanged at
                            // the grid area's solved available inline size.
                            if (!flex_item or grid_parent == null or plans[grid_parent.?].grid_template == null)
                                return error.UnsupportedInlineGridScope;
                            style.display = .block;
                        } else {
                            const parent = state.computed;
                            if (flex_item or state.within_flex_item or state.owner != null or anonymous_body != null or
                                !isDirectBodyChild(doc, i, body_index) or hasPhysicalBorder(style) or
                                (parent.style.direction orelse .ltr) != .ltr or
                                (parent.style.text_align orelse .start) != .start or
                                (parent.style.white_space orelse .normal) != .normal or
                                !try solitaryInlineGrid(doc, indexes, i, sheet, implied_shell, parent, allocator))
                                return error.UnsupportedInlineGridScope;
                            state.computed = computed;
                            state.color = style.color orelse state.color;
                            state.ws = style.white_space orelse .normal;
                            const owner = try addPlan(plans, &count, i, state, false, style);
                            plans[owner].solitary_inline_grid = true;
                            state.owner = owner;
                            states[i] = state;
                            continue;
                        }
                    }
                    const is_grid = style.display == .grid;
                    const is_flex = style.display == .flex or is_grid;
                    const passive_flex_rule = rule: {
                        if (!horizontal_rule or !fixed_stock_interaction or !flex_item or grid_item or is_flex or
                            state.owner != null or generated.active() or generated_scope_count != 0 or
                            (style.position orelse .static) != .static or
                            (style.display != null and style.display != .block) or style.width != null or style.height != null or
                            style.min_width != null or style.max_width != null or style.min_height != null or style.max_height != null or
                            style.margin_left == null or !cascade.MarginLength.isZero(style.margin_left) or
                            style.margin_right == null or !cascade.MarginLength.isZero(style.margin_right) or
                            style.margin_top == null or style.margin_top.? != .px or style.margin_top.?.px < 0 or
                            style.margin_bottom == null or style.margin_bottom.? != .px or style.margin_bottom.?.px < 0 or
                            !std.meta.eql(paddingFor(style, options.padding), @as(?layout.Insets, null)) or
                            style.outline_style != null or style.background_color != null or hasBackgroundImage(style) or
                            style.overflow_x != null or style.overflow_y != null or style.hasCornerPaint() or
                            hasTranslation(style) or style.box_shadow != null)
                            break :rule false;
                        const b = style.borders orelse break :rule false;
                        if (b.style_explicit_mask != 0b1111 or b.edges[0].style != .solid or
                            b.edges[1].style != .none or b.edges[2].style != .none or b.edges[3].style != .none)
                            break :rule false;
                        const host = plans[admitted_flex_owner orelse break :rule false];
                        break :rule host.fit_auto_scroll and host.flex_row != null and host.flex_row.?.direction == .column and !host.flex_row.?.wrap;
                    };
                    const overflow_x = style.overflow_x orelse .visible;
                    const overflow_y = style.overflow_y orelse .visible;
                    const sticky_profile = standards_body and receipt != null and
                        prefs.scroll_behavior == .static_fixed_offset and prefs.reference_runtime == .chromium_158_linux_headless_stock;
                    const sticky_clip = sticky_profile and !flex_item and overflow_x == .clip and overflow_y == .clip;
                    const svg_leaf = dom.eq(tag, "svg") and fixed_stock_interaction and
                        overflow_x == overflow_y and (overflow_x == .hidden or
                        (overflow_x == .visible and style.overflow_x == null and style.overflow_y == null));
                    const hidden_bfc = !svg_leaf and !flex_item and overflow_x == .hidden and overflow_y == .hidden;
                    const clipped_initial_indent: ?i32 = indent: {
                        const amount = style.text_indent orelse 0;
                        if (amount == 0) break :indent null;
                        const child = i + 1;
                        if (amount > 0 or !fixed_stock_interaction or !trusted or !standards_body or prefs.navigation_links or
                            !hidden_bfc or state.button or container_stage != null or generated.active() or generated.first_letter != null or
                            generated_scope_count != 0 or (!author_custom_button and
                            (style.display != .block or !isAny(tag, &.{ "div", "a", "p" }) or (style.position orelse .static) != .static)) or
                            style.width == null or style.width.? != .px or style.height == null or style.height.? != .px or
                            (style.white_space orelse .normal) != .nowrap or style.direction == .rtl or hasTranslation(style) or
                            (style.text_transform orelse .none) != .none or
                            (style.text_align orelse .start) != .left and (style.text_align orelse .start) != .start or
                            (style.text_align_last orelse .auto) != .auto or (style.text_decoration_line orelse .none) != .none or
                            child >= doc.nodes.len or doc.nodes[child].parent != @as(?u16, @intCast(i)) or
                            doc.nodes[child].kind != .text or dom.trim(doc.nodes[child].value).len == 0 or
                            (child + 1 < doc.nodes.len and doc.nodes[child + 1].parent == @as(?u16, @intCast(i))))
                            return error.UnsupportedTextIndent;
                        break :indent amount;
                    };
                    // An auto/auto column is still a scroll container. This
                    // path must prove all actual paint/scroll extents fit it
                    // after placement; no fallback to overflow:visible.
                    const fit_auto_scroll = is_flex and !is_grid and !flex_item and sticky_profile and
                        (style.position orelse .static) == .static and overflow_x == .auto and overflow_y == .auto and
                        style.flex_direction == .column and !style.hasCornerPaint() and !hasTranslation(style) and style.box_shadow == null and
                        opacity == 1 and (style.filter == null or style.filter == .none);
                    if (overflow_x == .auto and overflow_y == .auto and !is_flex and !flex_item and
                        !grid_item and !unproved_direction and sticky_profile and fixed_stock_interaction and
                        trusted and container_stage == null and options.scroll_y == 0 and
                        !generated.active() and generated.first_letter == null and
                        generated_scope_count == 0 and state.english_default_latin and dom.eq(tag, "div") and
                        ResponsiveTable.wrapperStyle(style))
                    {
                        if (ResponsiveTable.onlyChild(doc, i)) |table_node| {
                            const owner = state.owner orelse return error.UnsupportedResponsiveTableScope;
                            const parent = node.parent orelse return error.UnsupportedResponsiveTableScope;
                            const host = plans[owner];
                            if (host.id != @as(u32, parent) + 1 or host.block or host.flex_row != null or
                                host.grid_template != null or host.columns != null or host.generated or
                                host.navigation_href != null or hasTranslation(host.style) or
                                hiddenVisibility(host.style) or (host.style.position orelse .static) != .static or
                                responsive_table != null or nested_table != null)
                                return error.UnsupportedResponsiveTableScope;
                            // The provisional marker exists only to measure native used
                            // space. The real auto scrollport cannot be published until
                            // its non-overflowing table and final height are verified.
                            var marker = style;
                            marker.height = .{ .px = 1 };
                            const slot = try addPlan(plans, &count, i, state, false, marker);
                            plans[slot].flow_parent = owner;
                            responsive_table = .{ .plan = slot, .source = table_node };
                            state.owner = slot;
                            state.computed = computed;
                            states[i] = state;
                            continue;
                        }
                    }
                    if ((overflow_x != .visible or overflow_y != .visible) and !hidden_bfc and !sticky_clip and !fit_auto_scroll and !svg_leaf and
                        (!flex_item or grid_item or overflow_x == .scroll or overflow_y == .scroll or style.hasCornerPaint()))
                        return error.UnsupportedFlexOverflow;
                    if (is_grid and (opacity != 1 or generated_scope_count != 0 or shapeUnsupportedInGrid(style)))
                        return error.UnsupportedGridScope;
                    if (grid_item and shapeUnsupportedInGrid(style)) return error.UnsupportedGridScope;
                    const position = style.position orelse .static;
                    const column_spanner = (style.column_span orelse .none) == .all;
                    if (column_spanner) {
                        const owner = state.owner orelse return error.UnsupportedMulticolScope;
                        if (!standards_body or !trusted or unproved_direction or node.parent == null or
                            plans[owner].id != node.parent.? + 1 or plans[owner].columns == null or
                            button or horizontal_rule or flex_item or style.hasColumns() or
                            (style.display != null and style.display != .block) or (!normalBlockTag(tag) and !dom.eq(tag, "p")) or
                            (style.position orelse .static) != .static or (style.float orelse .none) != .none or
                            (style.clear orelse .none) != .none or style.hasCornerPaint() or hasTranslation(style) or
                            (style.opacity orelse 1) != 1 or generated.active() or generated_scope_count != 0)
                            return error.UnsupportedMulticolScope;
                    }
                    const is_multicol = style.hasColumns();
                    const clipped_control_label = author_custom_button and clipped_initial_indent != null;
                    // A fixed one-text-child control has no descendant flow to lay out. Its
                    // hidden overflow remains a separate shaped-ink proof, not a generic BFC.
                    const is_flow_root = style.display == .flow_root or (hidden_bfc and !clipped_control_label) or paint_containment;
                    const is_float = (style.float orelse .none) != .none;
                    // CSS Display §2.7: a floated inline box blockifies.
                    // This formatting context owns at most its own text
                    // line: it cannot isolate arbitrary element descendants
                    // or pretend that an auto-width float is definite.
                    const float_span = float_span: {
                        if (!is_float or !dom.eq(tag, "span") or receipt == null or style.width == null or style.width.? != .px or
                            (style.display != null and style.display != .block and style.display != .inline_box and style.display != .inline_block))
                            break :float_span false;
                        const child = i + 1;
                        if (child < doc.nodes.len and doc.nodes[child].parent == @as(u16, @intCast(i))) {
                            if (doc.nodes[child].kind != .text or
                                (child + 1 < doc.nodes.len and doc.nodes[child + 1].parent == @as(u16, @intCast(i))))
                                break :float_span false;
                        }
                        break :float_span true;
                    };
                    if (float_span) style.display = .block;
                    const clear = (style.clear orelse .none) != .none;
                    if (clear and !is_float and !is_flow_root and state.owner == null and trusted and standards_body and
                        !generated.active() and generated.first_letter == null and generated_scope_count == 0)
                        state.owner = try materializeClearAncestors(plans, &count, doc, i, body_index, states);
                    if (is_float or clear or is_flow_root) {
                        if (!standards_body or !trusted or unproved_direction or button or horizontal_rule or flex_item or is_flex or is_multicol or
                            position != .static or opacity != 1 or style.hasCornerPaint() or hasTranslation(style) or
                            generated.active() or generated_scope_count != 0 or
                            (style.display != null and style.display != .block and style.display != .flow_root) or
                            (!normalBlockTag(tag) and !dom.eq(tag, "p") and !float_span and !(style.display == .flow_root and dom.eq(tag, "span"))) or
                            (is_float and is_flow_root))
                            return error.UnsupportedFloatScope;
                        if (is_flow_root or state.owner != null) {
                            if (style.background_color) |paint| {
                                if (paint.a != 0 and paint.a != 255) return error.UnsupportedFloatScope;
                            }
                        }
                        if (state.owner) |owner| {
                            const container = plans[owner];
                            if (node.parent == null or container.id != node.parent.? + 1 or
                                container.flex_item or container.block or container.columns != null or
                                (container.style.position orelse .static) != .static or
                                (container.style.float orelse .none) != .none)
                                return error.UnsupportedFloatScope;
                        } else if (!isDirectBodyChild(doc, i, body_index)) {
                            return error.UnsupportedFloatScope;
                        }
                        if (is_flow_root) style.display = .block;
                    }
                    if (is_float and (style.width == null or style.width.? != .px)) return error.UnsupportedFloatScope;
                    if (is_multicol and (!standards_body or !trusted or unproved_direction or button or horizontal_rule or flex_item or is_flex or
                        position != .static or opacity != 1 or style.hasCornerPaint() or hasTranslation(style) or
                        generated.active() or generated_scope_count != 0 or style.text_decoration_line == .underline or
                        (style.display != null and style.display != .block) or
                        (!normalBlockTag(tag) and !dom.eq(tag, "p"))))
                        return error.UnsupportedMulticolScope;
                    if (state.owner) |owner| if (plans[owner].columns != null) {
                        // A split link needs real rectangles and independent
                        // hit testing. Never substitute its enclosing box.
                        if (dom.eq(tag, "a") and node_attrs.href != null) return error.UnsupportedFragmentedAction;
                        if (is_multicol) return error.UnsupportedMulticolScope;
                    };
                    if (style.hasCornerPaint() and (!standards_body or state.owner != null or button or horizontal_rule or
                        is_flex or generated.active() or generated_scope_count != 0 or
                        (!closed_select and !isAny(tag, &.{ "div", "main", "section", "article", "header", "footer", "nav", "aside", "p" }))))
                        return error.UnsupportedCornerPaintScope;
                    if (hasTranslation(style)) {
                        if (!standards_body or unproved_direction or button or horizontal_rule or flex_item or is_flex or
                            state.owner != null or generated.active() or generated_scope_count != 0 or opacity != 1 or
                            !isDirectBodyChild(doc, i, body_index) or
                            !isAny(tag, &.{ "div", "main", "section", "article", "header", "footer", "nav", "aside", "p" }))
                            return error.UnsupportedTranslationScope;
                    }
                    const owned_flex_stack = stack: {
                        if (!flex_item or grid_item or is_flex or button or !fixed_stock_interaction or
                            !standards_body or prefs.navigation_links or position != .static or
                            generated.active() or generated.first_letter != null or generated_scope_count != 0)
                            break :stack false;
                        const row = admitted_flex_owner orelse break :stack false;
                        if (!plans[row].owned_intrinsic_inner or node.parent == null or plans[row].id != node.parent.? + 1)
                            break :stack false;
                        const z = style.z_index orelse break :stack false;
                        if (z != .level or z.level <= 0 or !staticFlexStackStyle(style))
                            break :stack false;
                        // A hoisted positive level is correct only when
                        // its original ancestors introduce no real context.
                        var ancestor = node.parent;
                        while (ancestor) |parent| : (ancestor = doc.nodes[parent].parent) {
                            const host = states[parent].computed.style;
                            if (!staticFlexStackStyle(host) or
                                !flatFlexStackPosition(host) or
                                (host.z_index != null and host.z_index.? == .level))
                                break :stack false;
                        }
                        break :stack true;
                    };
                    if (flex_item and style.z_index != null) {
                        const stacking = style.z_index.?;
                        if (stacking == .level and !owned_flex_stack) return error.UnsupportedPositionScope;
                    }
                    var position_parent: ?usize = null;
                    var static_position_parent: ?usize = null;
                    var inline_static_block_start = false;
                    const flex_auto_margin = flex_item and !grid_item and !unproved_direction and !button and
                        standards_body and receipt != null and prefs.initial_pointer_outside and
                        prefs.reference_runtime == .chromium_158_linux_headless_stock and
                        (marginIsAuto(style.margin_left) or marginIsAuto(style.margin_right)) and
                        onlyFlexInlineAuto(style);
                    const flex_auto_block = auto_margin: {
                        if (!fixed_stock_interaction or !flex_item or grid_item or unproved_direction or button or
                            position != .static or (!marginIsAuto(style.margin_top) and !marginIsAuto(style.margin_bottom)) or
                            !onlyFlexBlockAuto(style))
                            break :auto_margin false;
                        const owner = plans[admitted_flex_owner orelse break :auto_margin false];
                        const rule = owner.flex_row orelse break :auto_margin false;
                        if (!owner.fit_auto_scroll or rule.direction != .column or rule.wrap or rule.wrap_reverse or
                            owner.style.height != null or owner.style.min_height != null or owner.style.max_height != null)
                            break :auto_margin false;
                        break :auto_margin true;
                    };
                    if (complexMargin(style) and (!standards_body or unproved_direction or
                        button or (flex_item and !flex_auto_margin and !flex_auto_block)))
                        return error.UnsupportedMarginContainingBlock;
                    const flex_ratio = preferredAspectRatio(style) != null and flex_item and !grid_item;
                    const abs_ratio = preferredAspectRatio(style) != null and position == .absolute and
                        (style.float orelse .none) == .none and (style.clear orelse .none) == .none and
                        overflow_x == .visible and overflow_y == .visible and style.clip == null;
                    if (abs_ratio) {
                        // This positioned ratio path has zero intrinsic
                        // contributions, not an approximation for subtrees.
                        for (doc.nodes[i + 1 ..], i + 1..) |descendant, j| {
                            if (!isDescendant(doc, j, i)) break;
                            if (descendant.kind == .element or (descendant.kind == .text and dom.trim(descendant.value).len != 0))
                                return error.UnsupportedAspectRatio;
                        }
                    }
                    if (preferredAspectRatio(style) != null and (!standards_body or unproved_direction or
                        (position != .static and !abs_ratio) or is_flex or (flex_item and !flex_ratio) or state.within_flex_item or
                        (style.display != null and style.display != .block) or
                        !(normalBlockTag(tag) or dom.eq(tag, "p")) or generated.active() or generated_scope_count != 0))
                        return error.UnsupportedAspectRatio;
                    if (requiresHeightFlow(style) and (!standards_body or unproved_direction or (is_flex and !is_grid) or (flex_item and !grid_item and !flex_ratio) or
                        (state.within_flex_item and !grid_item) or position == .relative or button or generated.active() or generated_scope_count != 0))
                        return error.UnsupportedHeightScope;
                    if (position == .fixed and (!sticky_profile or !isDirectBodyChild(doc, i, body_index) or
                        generated.active() or is_flex or state.owner != null or hasTranslation(style) or style.clip == .empty_rect))
                    {
                        if (fixed_subtree_node != null or !sticky_profile or !fixed_stock_interaction or options.scroll_y != 0 or
                            !normalBlockTag(tag) or (style.display != null and style.display != .block) or
                            generated.active() or is_flex or flex_item or state.within_flex_item or state.button or
                            (style.z_index == null or style.z_index.? != .level or style.z_index.?.level <= 0) or
                            !fixedSubtreeStyle(style) or !fixedSubtreeAncestors(doc, states, i))
                            return error.UnsupportedFixedScope;
                        // Only its flow parent is detached. Source parents/paint
                        // membership continue to come from the original DOM.
                        fixed_subtree_node = i;
                        state.owner = null;
                    }
                    if (position == .sticky and !sticky_profile) return error.UnsupportedStickyScope;
                    const sticky_flex_host = position == .sticky and is_flex and !is_grid and sticky_profile and
                        state.owner == null and !flex_item and isDirectBodyChild(doc, i, body_index) and
                        overflow_x == .visible and overflow_y == .visible and !hasTranslation(style) and
                        (style.flex_direction orelse .row) == .row and (style.flex_wrap orelse .nowrap) == .nowrap;
                    const clipped_before: ?OrthogonalOverlayPlan = isolated: {
                        if (generated.after) |after| if (clipTag(after.clip_path) == .polygon) return error.UnsupportedClipPathGeometry;
                        const before = generated.before orelse break :isolated null;
                        if (clipTag(before.clip_path) != .polygon) break :isolated null;
                        const proof = fixed_stock_interaction and fixed_capture_attributes and standards_body and
                            receipt != null and !flex_item and !is_flex and !is_multicol and !is_float and
                            !closed_select and state.owner == null and generated.first_letter == null and generated.after == null and
                            options.gap == 0 and options.padding == 0 and dom.eq(tag, "div");
                        const overlay = try polygonOverlayCandidate(before, style, proof);
                        // Isolated decoration has no competing children.
                        // An existing separately computed empty clip on a sole HR is safe.
                        const child = i + 1;
                        if (child < doc.nodes.len and doc.nodes[child].parent == @as(u16, @intCast(i))) {
                            if (doc.nodes[child].kind != .element or !dom.eq(doc.nodes[child].value, "hr") or
                                (child + 1 < doc.nodes.len and doc.nodes[child + 1].parent == @as(u16, @intCast(i))))
                                return error.UnsupportedClipPathGeometry;
                            var child_generated: GeneratedBoxes = .{};
                            const clipping = try compute(sheet, doc, indexes, child, computed, variable_storage.allocator(), allocator, implied_shell, &child_generated, null);
                            if (child_generated.active() or clipping.style.clip != .empty_rect or clipping.style.position != .absolute)
                                return error.UnsupportedClipPathGeometry;
                        }
                        generated.before = null;
                        break :isolated overlay;
                    };
                    // A CSS-sized SVG leaf can move as a single physical
                    // positioned box only under the existing, admitted
                    // ordinary relative containing-block geometry.
                    const absolute_svg_leaf = ornament: {
                        if (!fixed_stock_interaction or !svg_leaf or !dom.eq(tag, "svg") or position != .absolute or
                            options.scroll_y != 0 or prefs.navigation_links or state.within_flex_item or flex_item or grid_item or
                            generated.active() or opacity != 1 or
                            (isAutoPositionInset(style.left) and isAutoPositionInset(style.right)) or
                            (isAutoPositionInset(style.top) and isAutoPositionInset(style.bottom)))
                            break :ornament false;
                        const parent = node.parent orelse break :ornament false;
                        const owner = state.owner orelse break :ornament false;
                        const host = plans[owner];
                        if (state.positioned_parent != owner or host.id != parent + 1 or !normalBlockTag(doc.nodes[parent].value) or
                            host.style.position != .relative or host.style.z_index != null or hasTranslation(host.style) or
                            (host.style.display != null and host.style.display != .block) or host.flex_item or
                            host.flex_row != null or host.grid_template != null or host.columns != null or
                            !stickyViewportVisible(host.style))
                            break :ornament false;
                        break :ornament true;
                    };
                    // Relative zero-offset title remains its own box; the
                    // single anonymous text contribution is emitted below,
                    // at its own source ID and after used-width feedback.
                    const owned_title_parent: ?usize = title: {
                        if (!is_flex or is_grid or flex_item or grid_item or !state.within_flex_item or
                            position != .relative or !fixed_stock_interaction or !standards_body or !trusted or
                            unproved_direction or prefs.navigation_links or generated.active() or
                            generated.first_letter != null or generated_scope_count != 0 or
                            !isAny(tag, &.{ "a", "div" }) or style.width == null or style.width.? != .percent or
                            style.width.?.percent != 100 or style.text_decoration_line == .underline or
                            !isAutoPositionInset(style.left) or !isAutoPositionInset(style.right) or
                            !isAutoPositionInset(style.top) or !isAutoPositionInset(style.bottom) or
                            hasPhysicalBorder(style) or style.background_color != null or hiddenVisibility(style))
                            break :title null;
                        const owner = state.owner orelse break :title null;
                        const dom_parent = node.parent orelse break :title null;
                        const item = plans[owner];
                        const row = item.admitted_flex_owner orelse break :title null;
                        if (item.id != dom_parent + 1 or !item.flex_item or !plans[row].owned_intrinsic_inner or
                            item.navigation_href != null or item.generated) break :title null;
                        // A source-owned relative leaf with auto offsets
                        // has no displaced or positioned descendants. Keep
                        // its authored plan, then use normal flow for its
                        // paint placement rather than flagging the whole page
                        // as needing an out-of-flow positioning pass.
                        var text_nodes: usize = 0;
                        for (doc.nodes[i + 1 ..], i + 1..) |child, j| {
                            if (!isDescendant(doc, j, i)) break;
                            if (child.kind == .element) break :title null;
                            if (child.kind == .text and dom.trim(child.value).len != 0) text_nodes += 1;
                        }
                        if (text_nodes != 1) break :title null;
                        var neutral = style;
                        neutral.position = .static;
                        neutral.width = null;
                        if (!ownedIntrinsicFlowStyle(neutral)) break :title null;
                        for ([_]?cascade.PaddingLength{ style.padding_top, style.padding_right, style.padding_bottom, style.padding_left }) |edge| {
                            if (edge) |e| if (e != .px or e.px != 0) break :title null;
                        }
                        const group = try mapFlexRow(style);
                        if (group.direction != .row or group.wrap or group.justify != .start or group.alignment != .center or
                            group.column_gap != 0 or group.row_gap != 0)
                            break :title null;
                        break :title owner;
                    };
                    if (owned_title_parent) |parent| {
                        const slot = try addPlan(plans, &count, i, state, false, style);
                        plans[slot].owned_relative_title = true;
                        plans[slot].flow_parent = parent;
                        plans[slot].flex_row = try mapFlexRow(style);
                        state.owner = null;
                        state.positioned_parent = slot;
                        state.admitted_flex_parent = slot;
                        state.flex_parent = true;
                        state.within_flex_item = false;
                        states[i] = state;
                        continue;
                    }
                    const zero_offset_relative_grid = is_grid and !flex_item and !grid_item and !state.within_flex_item and
                        fixed_stock_interaction and standards_body and position == .relative and flatFlexStackPosition(style) and
                        staticFlexStackStyle(style) and stickyViewportVisible(style) and !hiddenVisibility(style) and
                        !prefs.navigation_links and !generated.active() and generated.first_letter == null and generated_scope_count == 0 and
                        !is_float and !clear and !is_flow_root and !unproved_direction and !button;
                    if (position != .static) {
                        const absolute_clipped_control = clipped_control_label and position == .absolute and
                            !isDirectBodyChild(doc, i, body_index) and state.positioned_parent != null and
                            state.owner == state.positioned_parent and node.parent != null and
                            plans[state.positioned_parent.?].id == node.parent.? + 1 and
                            plans[state.positioned_parent.?].style.position == .relative and
                            stickyViewportVisible(plans[state.positioned_parent.?].style) and
                            !isAutoPositionInset(style.right) and !isAutoPositionInset(style.top) and
                            isAutoPositionInset(style.left) and isAutoPositionInset(style.bottom) and
                            style.z_index == null and options.scroll_y == 0;
                        if (absolute_clipped_control) style.display = .block;
                        if (!standards_body or unproved_direction or (button and !absolute_clipped_control) or horizontal_rule or flex_item or (is_flex and !sticky_flex_host and !zero_offset_relative_grid) or
                            generated.active() or generated_scope_count != 0 or opacity != 1 or
                            (!absolute_clipped_control and !absolute_svg_leaf and !isAny(tag, &.{ "div", "main", "section", "article", "header", "footer", "nav", "aside", "p", "span" })))
                            return error.UnsupportedPositionScope;
                        if (position == .absolute and !isDirectBodyChild(doc, i, body_index)) {
                            const anchor = state.positioned_parent;
                            const source_anchor: ?u16 = if (anchor) |parent| @intCast(plans[parent].id - 1) else null;
                            // Intermediate static block boxes do not create
                            // containing blocks. Never cross a transform,
                            // fragmented context, or an unknown inline box.
                            var ancestor = node.parent;
                            var reached_anchor = anchor == null;
                            while (ancestor) |prior| : (ancestor = doc.nodes[prior].parent) {
                                if (source_anchor == prior) {
                                    const plan = plans[anchor.?];
                                    const pos = plan.style.position orelse .static;
                                    if ((pos != .relative and pos != .absolute) or
                                        (if (plan.style.z_index) |z| z == .level else false) or hasTranslation(plan.style))
                                        return error.UnsupportedPositionContainingBlock;
                                    reached_anchor = true;
                                    break;
                                }
                                if (prior == body_index) break;
                                const wrapper = states[prior].computed.style;
                                if ((!normalBlockTag(doc.nodes[prior].value) and !dom.eq(doc.nodes[prior].value, "p")) or
                                    (wrapper.position orelse .static) != .static or
                                    (wrapper.display != null and wrapper.display != .block) or
                                    (wrapper.float orelse .none) != .none or hasTranslation(wrapper) or
                                    wrapper.hasColumns() or wrapper.container_type != null or (wrapper.opacity orelse 1) != 1 or
                                    (wrapper.overflow_x orelse .visible) != .visible or (wrapper.overflow_y orelse .visible) != .visible)
                                    return error.UnsupportedPositionContainingBlock;
                            }
                            if (!reached_anchor) return error.UnsupportedPositionContainingBlock;
                            if ((isAutoPositionInset(style.left) and isAutoPositionInset(style.right)) or
                                (isAutoPositionInset(style.top) and isAutoPositionInset(style.bottom)))
                            {
                                // The hypothetical position is anchored to the
                                // immediate normal-flow parent, not converted
                                // to a default offset on a distant ancestor.
                                const immediate = state.owner orelse return error.UnsupportedPositionStaticInset;
                                if (node.parent == null or plans[immediate].id != node.parent.? + 1)
                                    return error.UnsupportedPositionStaticInset;
                                if (anchor != immediate) static_position_parent = immediate;
                                if (anchor == immediate and receipt != null and container_stage == null and
                                    dom.eq(tag, "span") and style.display == .inline_block and
                                    style.width != null and style.width.? == .px and fixedHeight(style.height) != null and
                                    !isAutoPositionInset(style.left) and isAutoPositionInset(style.right) and
                                    isAutoPositionInset(style.top) and isAutoPositionInset(style.bottom) and
                                    (style.vertical_align orelse .baseline) == .baseline and
                                    !plans[immediate].generated and plans[immediate].first_letter == null and
                                    !plans[immediate].anonymous_body and !plans[immediate].block and
                                    !plans[immediate].flex_item and plans[immediate].flow_parent == null and
                                    plans[immediate].flex_row == null and plans[immediate].grid_template == null and
                                    normalBlockTag(doc.nodes[node.parent.?].value) and
                                    try emptyInlineStaticPositionCohort(doc, indexes, sheet, node.parent.?, states[node.parent.?].computed, implied_shell, variable_storage.allocator(), allocator))
                                {
                                    inline_static_block_start = true;
                                    // CSS Display blockification determines the
                                    // internal block layout. It does not erase
                                    // the separately witnessed static axis.
                                    style.display = .block;
                                }
                            }
                            position_parent = anchor;
                            state.owner = null;
                        }
                        if ((position == .relative or position == .sticky) and (style.display == .inline_box or (dom.eq(tag, "span") and style.display != .block)))
                            return error.UnsupportedPositionScope;
                        if (position.outOfFlow() and
                            ((isAutoPositionInset(style.left) and isAutoPositionInset(style.right)) or
                                (isAutoPositionInset(style.top) and isAutoPositionInset(style.bottom))) and
                            (style.display == .inline_box or (dom.eq(tag, "span") and style.display != .block)))
                            return error.UnsupportedPositionStaticInset;
                        if (position.outOfFlow() and style.display == .inline_box) style.display = .block;
                    }
                    const grid_holder: ?usize = holder: {
                        if (!is_grid or !standards_body or (position != .static and !zero_offset_relative_grid) or flex_item or state.within_flex_item or
                            grid_item or is_float or clear or generated.active()) break :holder null;
                        const owner = state.owner orelse break :holder null;
                        const parent = node.parent orelse break :holder null;
                        const plan = plans[owner];
                        if (plan.id != parent + 1 or plan.block or plan.anonymous_body or plan.flex_item or plan.flex_row != null or
                            plan.grid_template != null or plan.columns != null or plan.generated or plan.navigation_href != null or
                            !normalBlockTag(doc.nodes[parent].value) or (plan.style.position orelse .static) != .static or
                            (plan.style.display != null and plan.style.display != .block) or
                            !(if (plan.style.width) |width| width == .px else
                                zero_offset_relative_grid and staticFlexStackStyle(plan.style) and
                                plan.style.min_width == null and plan.style.max_width == null and
                                plan.style.aspect_ratio == null and stickyViewportVisible(plan.style)) or
                            (plan.style.opacity orelse 1) != 1 or
                            (plan.style.float orelse .none) != .none or (plan.style.clear orelse .none) != .none)
                            break :holder null;
                        break :holder owner;
                    };
                    const anchor_flex_holder: ?usize = anchor: {
                        if (!dom.eq(tag, "a") or !is_flex or is_grid or flex_item or !state.within_flex_item or
                            !sticky_profile or position != .static or generated.active() or generated_scope_count != 0 or
                            opacity != 1 or hasTranslation(style) or style.hasCornerPaint() or style.box_shadow != null or
                            style.width != null or style.height != null or complexMargin(style) or
                            overflow_x != .visible or overflow_y != .visible or (style.flex_direction orelse .row) != .row or
                            (style.flex_wrap orelse .nowrap) != .nowrap)
                            break :anchor null;
                        const owner = state.owner orelse break :anchor null;
                        const dom_parent = node.parent orelse break :anchor null;
                        const item = plans[owner];
                        const list = item.admitted_flex_owner orelse break :anchor null;
                        if (item.id != dom_parent + 1 or !dom.eq(doc.nodes[dom_parent].value, "li") or
                            item.style.list_style != .none or !item.flex_item or item.flex_row != null or
                            !plans[list].flex_item or plans[list].flex_row == null or plans[list].flex_row.?.direction != .column)
                            break :anchor null;
                        break :anchor owner;
                    };
                    const primary_flex_holder: ?usize = main_row: {
                        if (!is_flex or is_grid or flex_item or !state.within_flex_item or !fixed_stock_interaction or
                            !dom.eq(tag, "div") or position != .static or generated.active() or generated_scope_count != 0 or
                            opacity != 1 or hasTranslation(style) or style.hasCornerPaint() or style.box_shadow != null or
                            style.width != null or style.height != null or complexMargin(style) or
                            overflow_x != .visible or overflow_y != .visible or (style.flex_direction orelse .row) != .row or
                            (style.flex_wrap orelse .nowrap) != .nowrap or style.justify_content != .space_between or style.align_items != .center)
                            break :main_row null;
                        const owner = state.owner orelse break :main_row null;
                        const actual_parent = node.parent orelse break :main_row null;
                        const member = plans[owner];
                        const outer = plans[member.admitted_flex_owner orelse break :main_row null];
                        if (member.id != actual_parent + 1 or !dom.eq(doc.nodes[actual_parent].value, "main") or
                            !member.flex_item or member.flex_row != null or outer.flex_row == null or outer.flex_row.?.direction != .row or
                            member.style.overflow_x != null or member.style.overflow_y != null or member.navigation_href != null)
                            break :main_row null;
                        break :main_row owner;
                    };
                    const nested_flex_holder: ?usize = holder: {
                        if (!is_flex or is_grid or style.display != .flex or !standards_body or receipt == null or
                            position != .static or flex_item or state.within_flex_item or generated.active() or
                            style.width != null or style.min_width != null or style.max_width != null or complexMargin(style) or
                            style.overflow_x == .hidden or style.overflow_x == .clip or style.overflow_y == .hidden or style.overflow_y == .clip)
                            break :holder null;
                        const owner = state.owner orelse break :holder null;
                        const parent = node.parent orelse break :holder null;
                        const host = plans[owner];
                        const within_flex_scope = scope: {
                            var ancestor = host.flow_parent;
                            while (ancestor) |q| : (ancestor = plans[q].flow_parent) {
                                if (plans[q].flex_item) break :scope true;
                            }
                            break :scope false;
                        };
                        if (host.id != parent + 1 or
                            (!isDirectBodyChild(doc, parent, body_index) and !within_flex_scope) or host.block or host.anonymous_body or
                            host.flex_item or host.flex_row != null or host.grid_template != null or
                            host.columns != null or host.generated or host.navigation_href != null or
                            (host.style.position orelse .static) != .static or
                            (host.style.display != null and host.style.display != .block) or
                            (host.style.opacity orelse 1) != 1 or host.style.hasCornerPaint() or hasTranslation(host.style) or
                            (host.style.overflow_x orelse .visible) != .visible or (host.style.overflow_y orelse .visible) != .visible)
                            break :holder null;
                        break :holder owner;
                    };
                    const capped_flex_holder: ?usize = holder: {
                        // Ordinary LTR block slot with physically independent
                        // inline size. Relative positioning is permitted on
                        // the real holder only when it consumes no offsets.
                        if (!fixed_stock_interaction or !standards_body or !is_flex or is_grid or flex_item or
                            state.within_flex_item or position != .static or unproved_direction or !dom.eq(tag, "div") or
                            generated.active() or generated_scope_count != 0 or opacity != 1 or
                            hasTranslation(style) or style.hasCornerPaint() or style.box_shadow != null or
                            style.width == null or style.width.? != .percent or style.width.?.percent != 100 or
                            style.max_width == null or style.max_width.? != .px or style.max_width.?.px == 0 or
                            style.min_width != null or style.height != null or style.min_height != null or style.max_height != null or
                            style.aspect_ratio != null or style.box_sizing != .border_box or
                            !marginIsAuto(style.margin_left) or !marginIsAuto(style.margin_right) or hasVerticalMargin(style) or percentagePaddingFor(style).any() or
                            (style.flex_direction orelse .row) != .row or (style.flex_wrap orelse .nowrap) != .nowrap or
                            style.justify_content != .space_between or
                            (style.align_items != .start and style.align_items != .flex_start) or
                            overflow_x != .visible or overflow_y != .visible) break :holder null;
                        const owner = state.owner orelse break :holder null;
                        const parent = node.parent orelse break :holder null;
                        const host = plans[owner];
                        const top_owner = host.flow_parent orelse break :holder null;
                        const top = plans[top_owner];
                        const outer = doc.nodes[parent].parent orelse break :holder null;
                        if (host.id != parent + 1 or top.id != outer + 1 or !isDirectBodyChild(doc, outer, body_index) or
                            !normalBlockTag(doc.nodes[parent].value) or !normalBlockTag(doc.nodes[outer].value) or
                            top.flow_parent != null or top.block or top.generated or top.anonymous_body or
                            top.flex_item or top.flex_row != null or top.grid_template != null or top.columns != null or
                            (top.style.position orelse .static) != .static or
                            host.block or host.generated or host.anonymous_body or host.flex_item or host.flex_row != null or
                            host.grid_template != null or host.columns != null or host.navigation_href != null or
                            host.style.position != .relative or !isAutoPositionInset(host.style.left) or
                            !isAutoPositionInset(host.style.right) or !isAutoPositionInset(host.style.top) or
                            !isAutoPositionInset(host.style.bottom) or hasTranslation(host.style) or
                            host.style.hasCornerPaint() or (host.style.opacity orelse 1) != 1 or
                            (host.style.overflow_x orelse .visible) != .visible or
                            (host.style.overflow_y orelse .visible) != .visible)
                            break :holder null;
                        break :holder owner;
                    };
                    const fixed_flex_holder: ?usize = holder: {
                        const original = fixed_subtree_node orelse break :holder null;
                        const owner = state.owner orelse break :holder null;
                        var at = node.parent orelse break :holder null;
                        if (!is_flex or is_grid or position != .static or flex_item or state.within_flex_item or
                            generated.active() or generated_scope_count != 0 or !fixedSubtreeStyle(style) or
                            (style.flex_direction orelse .row) != .row or (style.flex_wrap orelse .nowrap) != .nowrap)
                            break :holder null;
                        // The local fixed formatting space must own every
                        // intervening ordinary content box, not just a DOM
                        // ancestor with convenient geometry.
                        var plan_index = owner;
                        var hops: usize = 0;
                        while (true) {
                            const parent = plans[plan_index];
                            if (parent.id != at + 1 or parent.block or parent.generated or parent.anonymous_body or
                                parent.flex_item or parent.flex_row != null or parent.grid_template != null or
                                parent.columns != null or parent.navigation_href != null or
                                !fixedSubtreeStyle(parent.style) or
                                (parent.style.display != null and parent.style.display != .block))
                                break :holder null;
                            if (at == original) break :holder owner;
                            if (hops == 8 or (parent.style.position orelse .static) != .static or
                                (parent.style.float orelse .none) != .none) break :holder null;
                            const prev = parent.flow_parent orelse break :holder null;
                            if (prev >= plan_index) break :holder null;
                            plan_index = prev;
                            at = doc.nodes[at].parent orelse break :holder null;
                            hops += 1;
                        }
                    };
                    const nested_flex_item = proof: {
                        if (!is_flex or is_grid or !flex_item or !sticky_profile or position != .static or
                            generated.active() or generated_scope_count != 0 or opacity != 1 or hasTranslation(style) or
                            style.hasCornerPaint() or style.box_shadow != null or overflow_x != .visible or overflow_y != .visible or
                            ((style.flex_direction orelse .row) != .column and
                                !((style.flex_direction orelse .row) == .row and (style.flex_wrap orelse .nowrap) == .nowrap and
                                    (style.justify_content orelse .start) == .space_between and style.align_items == .center)) or
                            style.flex_wrap == .wrap_reverse or
                            (style.flex_basis orelse .auto) != .auto or (style.flex_grow orelse 0) != 0)
                            break :proof false;
                        const parent = admitted_flex_owner orelse break :proof false;
                        const host = plans[parent];
                        if (!host.fit_auto_scroll or host.flex_item or host.flex_row == null or host.flex_row.?.direction != .column)
                            break :proof false;
                        if (dom.eq(tag, "ul") and (style.list_style != .none or style.padding_left == null or
                            style.margin_top == null or style.margin_bottom == null))
                            break :proof false;
                        if ((style.flex_direction orelse .row) == .row and !isAny(tag, &.{ "h1", "h2", "h3", "h4", "h5", "h6", "div", "section" })) break :proof false;
                        if ((style.flex_direction orelse .row) == .column and !isAny(tag, &.{ "ul", "div", "section", "nav", "aside" })) break :proof false;
                        break :proof true;
                    };
                    const max_content_toolbar = intrinsic_row: {
                        if (!is_flex or is_grid or !flex_item or !fixed_stock_interaction or !dom.eq(tag, "div") or
                            position != .static or opacity != 1 or generated.active() or generated_scope_count != 0 or
                            hasTranslation(style) or style.hasCornerPaint() or style.box_shadow != null or
                            style.width != null or style.height != null or style.min_width != null or style.max_width != null or
                            style.min_height != null or style.max_height != null or style.aspect_ratio != null or
                            overflow_x != .visible or overflow_y != .visible or complexMargin(style) or
                            (style.flex_direction orelse .row) != .row or style.flex_wrap == .wrap_reverse or
                            (style.justify_content != null and style.justify_content != .flex_start and style.justify_content != .start) or
                            (style.align_items != null and style.align_items != .stretch and style.align_items != .center) or
                            (style.flex_basis orelse .auto) != .auto or (style.flex_grow orelse 0) != 0)
                            break :intrinsic_row false;
                        const owner = plans[admitted_flex_owner orelse break :intrinsic_row false];
                        break :intrinsic_row owner.primary_flex_row and node.parent != null and owner.id == node.parent.? + 1;
                    };
                    const fixed_intrinsic_flex = measured: {
                        if (!is_flex or is_grid or !flex_item or !fixed_stock_interaction or
                            fixed_subtree_node == null or position != .static or generated.active() or
                            generated_scope_count != 0 or !fixedSubtreeStyle(style) or !normalBlockTag(tag) or
                            style.width != null or style.height != null or style.min_width != null or style.max_width != null or
                            style.min_height != null or style.max_height != null or style.aspect_ratio != null or
                            complexMargin(style) or (style.flex_direction orelse .row) != .row or
                            (style.flex_wrap orelse .nowrap) != .nowrap or
                            (style.justify_content != null and style.justify_content != .start and style.justify_content != .flex_start) or
                            (style.align_items != null and style.align_items != .stretch and style.align_items != .center) or
                            (style.flex_basis orelse .auto) != .auto or (style.flex_grow orelse 0) != 0)
                            break :measured false;
                        const owner = plans[admitted_flex_owner orelse break :measured false];
                        break :measured owner.fixed_nested_row and node.parent != null and owner.id == node.parent.? + 1;
                    };
                    // A dedicated owner-graph lane admits neither selector
                    // exceptions nor layout guesses. The outer auto item,
                    // intermediate wrappers, row and row members all retain
                    // separate plan IDs; layout validates the complete graph.
                    const owned_flex_chain: ?usize = chain: {
                        if (!state.within_flex_item or !standards_body or receipt == null or !trusted or
                            !fixed_stock_interaction or flex_item or grid_item or is_grid or is_float or clear or
                            is_flow_root or unproved_direction or generated.active() or generated.first_letter != null or
                            generated_scope_count != 0 or !ownedIntrinsicFlowStyle(style)) break :chain null;
                        const owner = state.owner orelse break :chain null;
                        const parent = node.parent orelse break :chain null;
                        const given = plans[owner];
                        if (given.id != parent + 1 or given.block or given.generated or !ownedIntrinsicFlowStyle(given.style))
                            break :chain null;
                        const host = state.owned_auto_flex_host orelse earliest: {
                            if (is_flex or !given.flex_item or given.flex_row != null or given.style.width != null or
                                (given.style.flex_basis orelse .auto) != .auto) break :chain null;
                            const row = given.admitted_flex_owner orelse break :chain null;
                            const outer = plans[row].flex_row orelse break :chain null;
                            if (outer.direction != .row or outer.wrap) break :chain null;
                            break :earliest owner;
                        };
                        if (is_flex) {
                            if (!isAny(tag, &.{ "div", "section", "ul", "ol", "nav" }) or
                                (style.flex_direction orelse .row) != .row or (style.flex_wrap orelse .nowrap) != .nowrap or
                                !isAnyFlexJustify(style.justify_content orelse .flex_start)) break :chain null;
                        } else if (!normalBlockTag(tag) or (style.display != null and style.display != .block)) {
                            break :chain null;
                        }
                        break :chain host;
                    };
                    const owned_intrinsic_inner = owned_flex_chain != null and is_flex;
                    const nested_column_subgrid = is_grid and flex_item and grid_parent != null and
                        standards_body and receipt != null and position == .static and !generated.active() and opacity == 1 and
                        !hiddenVisibility(style) and !style.hasCornerPaint() and !hasTranslation(style) and style.box_shadow == null and
                        (if (style.grid_template_columns) |tracks| tracks.subgrid else false);
                    if (fit_auto_scroll and nested_flex_holder == null) return error.UnsupportedFlexOverflow;
                    if (is_flex and !nested_column_subgrid and !nested_flex_item and !max_content_toolbar and !fixed_intrinsic_flex and !owned_intrinsic_inner and anchor_flex_holder == null and primary_flex_holder == null and (!standards_body or flex_item or state.within_flex_item or
                        generated.active() or opacity != 1 or style.text_decoration_line == .underline or
                        (grid_holder == null and nested_flex_holder == null and capped_flex_holder == null and fixed_flex_holder == null and (state.owner != null or !isDirectBodyChild(doc, i, body_index))) or
                        !isAny(tag, &.{ "main", "div", "section", "article", "nav", "aside", "header", "footer" })))
                        return error.UnsupportedFlexContainer;
                    const heading = isAny(tag, &.{ "h1", "h2", "h3", "h4", "h5", "h6" });
                    const ordinary_heading = heading and trusted and style.font_size != null and computed.font_weight_authored and
                        style.margin_top != null and style.margin_bottom != null and
                        !generated.active() and generated.first_letter == null and hasOnlyInlineChildren(doc, i);
                    const ordinary_flex_descendant = (owned_flex_chain != null and !is_flex) or scope: {
                        if (!state.within_flex_item or !standards_body or receipt == null or is_flex or is_float or clear or
                            is_flow_root or position != .static or generated.active() or generated_scope_count != 0 or
                            opacity != 1 or hasTranslation(style) or style.hasCornerPaint() or style.hasColumns() or
                            (!normalBlockTag(tag) and !dom.eq(tag, "p") and !ordinary_heading) or (style.display != null and style.display != .block) or
                            (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible)
                            break :scope false;
                        const owner = state.owner orelse break :scope false;
                        const host = plans[owner];
                        if (node.parent == null or host.id != node.parent.? + 1 or !host.flex_item or host.grid_item != null or
                            host.block or host.navigation_href != null or host.generated or host.style.width == null or
                            (host.style.flex_basis orelse .auto) != .auto or (host.style.flex_grow orelse 0) != 0 or
                            (host.style.flex_shrink orelse 1) != 0)
                            break :scope false;
                        break :scope true;
                    };
                    if (state.within_flex_item and anchor_flex_holder == null and primary_flex_holder == null and !owned_intrinsic_inner and !ordinary_flex_descendant and
                        !(if (state.owner) |owner| plans[owner].inline_svg_child == i else false) and !isAny(tag, &.{ "span", "br" }))
                        return error.UnsupportedFlexItem;
                    if (opacity != 1 and (!standards_body or state.owner != null or generated.active()))
                        return error.UnsupportedOpacityGroup;
                    if (state.owner) |owner| {
                        if ((plans[owner].style.opacity orelse 1) != 1 and !isAny(tag, &.{ "span", "br" }))
                            return error.UnsupportedOpacityGroup;
                    }
                    if (generated.first_letter != null) {
                        const child = i + 1;
                        if (!trusted or !standards_body or unproved_direction or button or horizontal_rule or state.owner != null or
                            is_flex or is_float or clear or is_flow_root or is_multicol or
                            generated.active() or position != .static or (style.white_space orelse .normal) != .normal or
                            !(normalBlockTag(tag) or dom.eq(tag, "p")) or
                            !isDirectBodyChild(doc, i, body_index) or child >= doc.nodes.len or
                            doc.nodes[child].parent != @as(u16, @intCast(i)) or doc.nodes[child].kind != .text or
                            (child + 1 < doc.nodes.len and doc.nodes[child + 1].parent == @as(u16, @intCast(i))))
                            return error.UnsupportedFirstLetter;
                    }
                    if (generated.active()) {
                        if (options.gap != 0 or options.padding != 0 or state.owner != null or hasBoxStyle(style) or
                            !isAny(tag, &.{ "div", "section", "main", "article", "header", "footer" }) or
                            (style.display != null and style.display != .block) or generated_scope_count == generated_scopes.len)
                            return error.UnsupportedGeneratedBox;
                        if (isDirectBodyChild(doc, i, body_index)) anonymous_body = null;
                        if (generated.before) |before| try addGeneratedPlan(plans, &count, i, false, before);
                        generated_scopes[generated_scope_count] = .{ .index = i, .after = generated.after };
                        generated_scope_count += 1;
                    }
                    // An immediate SVG flex item blockifies. CSS
                    // vertical-align only enters inline line layout or a
                    // table-cell, not the flex algorithm's cross-axis sizing.
                    if (flex_item and !grid_item and fixed_stock_interaction and dom.eq(tag, "svg") and
                        (style.display == null or style.display == .block or style.display == .inline_box or style.display == .inline_block))
                        style.vertical_align = null;
                    const icon_only_host: ?usize = if (state.owner) |owner|
                        (if (plans[owner].inline_svg_child == i) owner else null)
                    else
                        null;
                    if (style.vertical_align) |alignment| if (alignment != .baseline and icon_only_host == null) {
                        // Only one direct text span in an established ordinary line box.
                        const parent = node.parent orelse return error.UnsupportedVerticalAlign;
                        const owner = state.owner orelse return error.UnsupportedVerticalAlign;
                        const plan = plans[owner];
                        if (!trusted or !standards_body or !dom.eq(tag, "span") or plan.id != parent + 1 or
                            plan.flow_parent != null or plan.block or plan.flex_item or plan.navigation_href != null or
                            !normalBlockTag(doc.nodes[parent].value) or style.position != null or hasBoxStyle(style) or
                            generated.active() or plan.first_letter != null or (style.white_space orelse .normal) != .normal or
                            i + 1 >= doc.nodes.len or doc.nodes[i + 1].parent != @as(u16, @intCast(i)) or doc.nodes[i + 1].kind != .text or
                            (i + 2 < doc.nodes.len and doc.nodes[i + 2].parent == @as(u16, @intCast(i))))
                            return error.UnsupportedVerticalAlign;
                        state.mixed_size = true;
                    };
                    if (dom.eq(tag, "svg")) {
                        if (svg_leaf) {
                            if (!computed.width_authored and style.width == null) {
                                if (try svgIntegerGeometry(element.attributes, "width")) |width| style.width = .{ .px = width };
                            }
                            if (!computed.height_authored and style.height == null) {
                                if (try svgIntegerGeometry(element.attributes, "height")) |height| style.height = .{ .px = height };
                            }
                        }
                        if (icon_only_host) |owner| {
                            if (plans[owner].fixed_block_svg) {
                                if (!svg_leaf or flex_item or grid_item or !state.within_flex_item or
                                    style.display != .block or !computed.height_authored or computed.width_authored or
                                    style.width != null or style.color == null or position != .static or
                                    generated.active() or generated.first_letter != null or generated_scope_count != 0 or
                                    style.z_index != null or !fixedSubtreeStyle(style) or hasPhysicalBorder(style) or
                                    style.hasCornerPaint() or !zeroRowMargins(style) or style.min_width != null or
                                    style.max_width != null or style.min_height != null or style.max_height != null or
                                    style.padding_top != null or style.padding_bottom != null or style.padding_left != null or
                                    style.padding_right != null or style.background_color != null)
                                    return error.UnsupportedInlineSvg;
                                const height = fixedHeight(style.height) orelse return error.UnsupportedSvgViewport;
                                if (height == 0 or height > layout.max_viewport_axis) return error.UnsupportedSvgViewport;
                                var raw_view_box: ?[]const u8 = null;
                                for (element.attributes) |attr| {
                                    if (std.ascii.eqlIgnoreCase(attr.name, "width") or std.ascii.eqlIgnoreCase(attr.name, "height"))
                                        return error.UnsupportedSvgViewport;
                                    if (std.ascii.eqlIgnoreCase(attr.name, "viewBox")) {
                                        if (raw_view_box != null) return error.UnsupportedSvgViewport;
                                        raw_view_box = attr.value;
                                    }
                                }
                                const unit = layout.subpixels_per_px;
                                const width_64 = try svg_shapes.integralViewBoxWidth64(raw_view_box orelse return error.UnsupportedSvgViewport, height * unit);
                                plans[owner].inline_svg_line = .{
                                    .width = (width_64 + unit / 2) / unit,
                                    .image_width_64 = width_64,
                                    .svg_height_64 = height * unit,
                                    // display:block yields the same outer
                                    // content height and no baseline strut.
                                    .line_height_64 = height * unit,
                                    .offset_y_64 = 0,
                                };
                                if (css_len == 0) return error.UnsupportedInlineSvg;
                                var painted_style = computed;
                                painted_style.style = style;
                                plans[owner].svg_picture = try attachBlockSvgPictureWithFill(proof_storage.allocator(), allocator,
                                    doc, indexes, i, painted_style, style.color, sheet, .{
                                        .x = 0, .y = 0, .width = @as(f64, @floatFromInt(width_64)) / unit, .height = @floatFromInt(height),
                                    });
                                state.paint_clipped = true;
                                states[i] = state;
                                continue;
                            }
                            if (!svg_leaf or flex_item or grid_item or !state.within_flex_item or state.owner != owner or
                                style.display != .inline_block or style.width == null or style.width.? != .px or
                                fixedHeight(style.height) == null or position != .static or generated.active() or
                                style.z_index != null or style.clip != null or hasPhysicalBorder(style) or style.hasCornerPaint() or
                                hasTranslation(style) or style.box_shadow != null or opacity != 1 or !zeroRowMargins(style) or
                                style.min_width != null or style.max_width != null or style.min_height != null or style.max_height != null or
                                style.padding_top != null or style.padding_bottom != null or style.padding_left != null or style.padding_right != null or
                                style.background_color != null or hasBackgroundImage(style) or style.outline_style != null or
                                style.pointer_events == .none or hiddenVisibility(style))
                                return error.UnsupportedInlineSvg;
                            const width = style.width.?.px;
                            const height = fixedHeight(style.height).?;
                            const strut = try resolveTrustedMetrics(prefs.text_metrics.?, states[node.parent.?].computed, "A", false, loaded_ahem);
                            if ((strut.face.face_id != 1 and strut.face.face_id != 2) or !strut.face.ordinary_cell_ink)
                                return error.UnsupportedInlineSvg;
                            plans[owner].inline_svg_line = try measureInlineSvgLine(strut, width, height, style.vertical_align orelse .baseline);
                            plans[owner].svg_picture = try attachSvgPicture(proof_storage.allocator(), doc, indexes, i, style, state.color orelse state.ua_text_color, if (css_len != 0) sheet else null);
                            state.paint_clipped = true;
                            states[i] = state;
                            continue;
                        }
                        // Row/column flex items blockify their outer display.
                        // Use the same computed host values and the true flex
                        // solver, never substitute a fixed-position icon.
                        const fixed_in_flow = state.owner == null and
                            (if (flex_item)
                                !grid_item and !state.within_flex_item and !unproved_direction and
                                    (style.display == null or style.display == .block or style.display == .inline_block or style.display == .inline_box) and
                                    !marginIsNegative(style.margin_left) and !marginIsNegative(style.margin_right)
                            else
                                style.display == .block and isDirectBodyChild(doc, i, body_index));
                        const svg = svg_leaf and (fixed_in_flow and position == .static or
                            absolute_svg_leaf and position_parent != null and style.width != null and style.width.? == .px and
                                fixedHeight(style.height) != null and zeroRowMargins(style) and style.background_color == null and
                                !hasBackgroundImage(style) and style.clip_path == null and style.filter == null and style.backdrop_filter == null) and
                            !is_flex and !is_float and !clear and !is_multicol and
                            !generated.active() and generated.first_letter == null and generated_scope_count == 0 and
                            style.z_index == null and style.clip == null and
                            !hasPhysicalBorder(style) and !style.hasCornerPaint() and !hasTranslation(style) and style.box_shadow == null and
                            style.vertical_align == null and opacity == 1 and style.width != null and style.height != null and
                            style.min_width == null and style.max_width == null and style.min_height == null and style.max_height == null and
                            style.padding_top == null and style.padding_bottom == null and style.padding_left == null and style.padding_right == null;
                        if (!svg) return error.UnsupportedInlineSvg;
                        const picture = try attachSvgPicture(proof_storage.allocator(), doc, indexes, i, style, state.color orelse state.ua_text_color, if (css_len != 0) sheet else null);
                        if (!flex_item) anonymous_body = null;
                        style.display = .block;
                        const owner = try addPlan(plans, &count, i, state, false, style);
                        plans[owner].flex_item = flex_item;
                        plans[owner].svg_picture = picture;
                        plans[owner].admitted_flex_owner = admitted_flex_owner;
                        plans[owner].positioned_parent = position_parent;
                        // Descendants are graphical primitives, not CSS boxes
                        // or HTML text to place. Selector topology stays indexed.
                        state.paint_clipped = true;
                        states[i] = state;
                        continue;
                    }
                    if (dom.eq(tag, "img") and prefs.offline_images != null) {
                        if (icon_only_host) |owner| {
                            // For a sole inline replacement in this shrink-to-fit
                            // flex item, percentage max-width is cyclic during
                            // its intrinsic contribution. At layout, the line
                            // checks the item kept its full natural used width.
                            const capped_owner = plans[owner].admitted_flex_owner;
                            const cyclic_max = if (capped_owner) |row| plans[row].capped_nested_row and
                                style.max_width != null and style.max_width.? == .percent and style.max_width.?.percent == 100 else false;
                            if (node.parent == null or plans[owner].id != node.parent.? + 1 or !plans[owner].flex_item or
                                !state.within_flex_item or flex_item or grid_item or is_float or clear or is_multicol or
                                generated.active() or generated.first_letter != null or style.z_index != null or style.clip != null or
                                (style.display != null and style.display != .inline_box) or position != .static or opacity != 1 or
                                !rowStyleBase(style) or hasPhysicalBorder(style) or style.hasCornerPaint() or hasBackgroundImage(style) or
                                style.background_color != null or (style.outline_style orelse .none) != .none or
                                !zeroRowMargins(style) or hiddenVisibility(style) or style.pointer_events == .none or
                                (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
                                style.min_width != null or (style.max_width != null and !cyclic_max) or style.min_height != null or style.max_height != null or
                                style.width != null or !computed.width_authored)
                                return error.UnsupportedHtmlImageScope;
                            const declared_height = fixedHeight(style.height) orelse return error.UnsupportedHtmlImageSizing;
                            const pad = try rowPadding(style);
                            if (pad.left != 0 or pad.right != 0 or pad.top > 8 or pad.bottom > 8)
                                return error.UnsupportedHtmlImageSizing;
                            const height = if (style.box_sizing == .border_box) declared_height -| (pad.top + pad.bottom) else declared_height;
                            if (height == 0) return error.UnsupportedHtmlImageSizing;
                            var src: ?[]const u8 = null;
                            for (element.attributes) |attr| {
                                if (dom.eq(attr.name, "src")) {
                                    if (src != null) return error.UnprovedHtmlImageResource;
                                    src = attr.value;
                                } else if (isAny(attr.name, &.{ "width", "height" })) {
                                    _ = try html_image.attrsDimension(attr.value);
                                } else if (!isAny(attr.name, &.{ "alt", "class", "id", "aria-hidden", "style", "decoding" }))
                                    return error.UnsupportedHtmlImageScope;
                            }
                            const bytes = prefs.offline_images.?.availableSrc(src orelse return error.UnprovedHtmlImageResource) orelse
                                return error.UnprovedHtmlImageResource;
                            const art = try static_svg_background.readHostedSvg(bytes, null);
                            const strut = try resolveTrustedMetrics(prefs.text_metrics.?, states[node.parent.?].computed, "A", false, loaded_ahem);
                            const exact = @floor(@as(f64, @floatFromInt(height)) * art.width / art.height * layout.subpixels_per_px);
                            if (!std.math.isFinite(exact) or exact < layout.subpixels_per_px or exact > 128 * layout.subpixels_per_px)
                                return error.UnsupportedHtmlImageSizing;
                            const width_64: u32 = @intFromFloat(exact);
                            const unit = layout.subpixels_per_px;
                            var line = try measureInlineSvgLine(strut, (width_64 + unit / 2) / unit, height + pad.top + pad.bottom, style.vertical_align orelse .baseline);
                            line.image_width_64 = width_64;
                            line.offset_y_64 += pad.top * layout.subpixels_per_px;
                            line.svg_height_64 = height * layout.subpixels_per_px;
                            const picture = try proof_storage.allocator().create(svg_shapes.Picture);
                            picture.* = art.picture;
                            plans[owner].inline_svg_line = line;
                            plans[owner].svg_picture = picture;
                            state.paint_clipped = true;
                            states[i] = state;
                            continue;
                        }
                        if (!fixed_stock_interaction or !standards_body or !isDirectBodyChild(doc, i, body_index) or
                            state.owner != null or flex_item or grid_item or is_flex or is_float or clear or is_multicol or
                            position != .static or generated.active() or generated.first_letter != null or generated_scope_count != 0 or
                            style.display != .block or !rowStyleBase(style) or style.z_index != null or style.clip != null or
                            hasPhysicalBorder(style) or style.hasCornerPaint() or hasBackgroundImage(style) or
                            (style.outline_style orelse .none) != .none or (style.vertical_align orelse .baseline) != .baseline or
                            (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
                            style.min_width != null or style.min_height != null or style.max_height != null or
                            !std.meta.eql(try rowPadding(style), layout.Insets{}))
                            return error.UnsupportedHtmlImageScope;
                        var src: ?[]const u8 = null;
                        var w: html_image.Axis = .{ .css_authored = computed.width_authored };
                        var h: html_image.Axis = .{ .css_authored = computed.height_authored };
                        for (element.attributes) |attr| {
                            if (dom.eq(attr.name, "src")) {
                                if (src != null) return error.UnprovedHtmlImageResource;
                                src = attr.value;
                            } else if (dom.eq(attr.name, "width")) {
                                if (w.hint != null) return error.UnsupportedHtmlImageSizing;
                                w.hint = try html_image.attrsDimension(attr.value);
                            } else if (dom.eq(attr.name, "height")) {
                                if (h.hint != null) return error.UnsupportedHtmlImageSizing;
                                h.hint = try html_image.attrsDimension(attr.value);
                            } else if (!isAny(attr.name, &.{ "alt", "class", "id", "aria-hidden", "style", "loading", "decoding" }))
                                return error.UnsupportedHtmlImageScope;
                        }
                        if (style.width) |value| {
                            if (value != .px) return error.UnsupportedHtmlImageSizing;
                            w.css = value.px;
                        }
                        if (style.height) |value| h.css = switch (value) {
                            .auto => null,
                            .px => |pixels| pixels,
                            else => return error.UnsupportedHtmlImageSizing,
                        };
                        const bytes = prefs.offline_images.?.availableSrc(src orelse return error.UnprovedHtmlImageResource) orelse
                            return error.UnprovedHtmlImageResource;
                        const art = try static_svg_background.readHostedSvg(bytes, null);
                        if (style.object_fit == .cover and art.dimensions_present) {
                            const vb = art.picture.view_box;
                            // The hosted SVG's internal (meet) viewport maps
                            // onto the object-fit cover viewport only when the
                            // natural aspect ratio and viewBox agree.
                            if (vb.width * art.height != vb.height * art.width)
                                return error.UnsupportedHtmlImageScope;
                        }

                        const dims = try html_image.resolve(w, h, style.max_width, (body_flow orelse return error.UnsupportedHtmlImageScope).width, .{
                            .w = art.width,
                            .h = art.height,
                            .has_dimensions = art.dimensions_present,
                        });
                        const picture = try proof_storage.allocator().create(svg_shapes.Picture);
                        picture.* = art.picture;
                        style.width = .{ .px = dims.width };
                        style.height = null;
                        style.max_width = null;
                        anonymous_body = null;
                        const owner = try addPlan(plans, &count, i, state, false, style);
                        plans[owner].svg_picture = picture;
                        plans[owner].replaced_block_size = dims;
                        state.paint_clipped = true;
                        states[i] = state;
                        continue;
                    }
                    if (select and !closed_select) return error.UnsupportedClosedSelectScope;
                    if (isAny(tag, &.{ "input", "img", "video", "audio", "table" })) return error.UnsupportedElement;
                    const typed_bands = if (style.background_image) |image| image.horizontal == .image else false;
                    var inline_bands_anchor = false;
                    if (typed_bands or style.box_decoration_break == .clone) {
                        const owner = state.owner orelse return error.UnsupportedInlineBandScope;
                        if (!typed_bands or style.box_decoration_break != .clone or !trusted or !fixed_stock_interaction or
                            !fixed_capture_attributes or !standards_body or receipt == null or prefs.navigation_links or
                            !dom.eq(tag, "a") or node_attrs.href == null or node_attrs.duplicate_href or generated.active() or
                            generated.first_letter != null or flex_item or style.display != .inline_box or position != .static or
                            style.color == null or style.text_decoration_line != .none or style.background_color != null or
                            hasPhysicalBorder(style) or style.hasCornerPaint() or
                            !std.meta.eql(paddingFor(style, 0) orelse layout.Insets{}, layout.Insets{}) or percentagePaddingFor(style).any() or
                            style.box_shadow != null or style.outline_style != null or (style.opacity orelse 1) != 1 or
                            hasTranslation(style) or hiddenVisibility(style) or style.width != null or style.height != null or
                            plans[owner].inline_bands_anchor != null or plans[owner].first_letter != null or plans[owner].generated or
                            plans[owner].block or plans[owner].anonymous_body or plans[owner].id == 0 or
                            !solePlainInlineAnchor(doc, plans[owner].id - 1, i)) return error.UnsupportedInlineBandScope;
                        const repeat_mode = style.background_repeat orelse return error.UnsupportedInlineBandScope;
                        const size = style.background_size orelse return error.UnsupportedInlineBandScope;
                        const pos = style.background_position orelse return error.UnsupportedInlineBandScope;
                        if (!std.ascii.eqlIgnoreCase(repeat_mode.raw, "no-repeat")) return error.UnsupportedInlineBandScope;
                        _ = try bandBackgroundSize(size.raw);
                        if (pos.horizontal != .position) _ = cascade.StaticBackground.HorizontalBands.parsePosition(pos.raw) catch return error.UnsupportedInlineBandScope;
                        plans[owner].inline_bands_anchor = @intCast(i);
                        inline_bands_anchor = true;
                    }
                    // CSS Display 3 §2.7: a legacy inline-block that
                    // blockifies loses its inline flow-root nature. Do not
                    // apply an outer inline baseline to these boxes, but leave
                    // ordinary in-flow atomic inline-blocks on the existing
                    // fail-closed path until their line layout is measured.
                    const inert_legacy_flex_leaf = fixed_stock_interaction and standards_body and
                        !prefs.navigation_links and flex_item and !grid_item and position == .static and
                        !generated.active() and generated.first_letter == null and generated_scope_count == 0 and
                        (if (admitted_flex_owner) |owner|
                            plans[owner].flex_row != null and node.parent != null and plans[owner].id == node.parent.? + 1
                        else false) and
                        inertLegacyFlexLeaf(doc, i, indexes[i].element.?.attributes, style);
                    const blockified_inline_block = style.display == .inline_block and
                        standards_body and receipt != null and !generated.active() and
                        generated.first_letter == null and generated_scope_count == 0 and
                        (isAny(tag, &.{ "div", "span" }) or inert_legacy_flex_leaf) and
                        ((flex_item and !position.outOfFlow() and (admitted_flex_owner != null or grid_item)) or
                            (position.outOfFlow() and !flex_item and !grid_item and state.owner == null and
                                (isDirectBodyChild(doc, i, body_index) or
                                    // The nested absolute path already proved
                                    // the real containing block. One definite
                                    // inset per axis needs no hypothetical flow.
                                    (position == .absolute and position_parent != null and
                                        isAutoPositionInset(style.left) != isAutoPositionInset(style.right) and
                                        isAutoPositionInset(style.top) != isAutoPositionInset(style.bottom)))));

                    if (blockified_inline_block) style.display = .block;
                    if (style.display == .inline_block or
                        (style.display == .inline_box and !inline_bands_anchor and !(direct_body_inline and !hasBoxStyle(style))))
                        return error.UnsupportedDisplay;
                    if (style.color_scheme != null and button and indexes[i].element.?.disabled)
                        return error.UnsupportedThemedDisabledButton;
                    state.color = style.color orelse if (button and style.color_scheme != null)
                        (if (computed.text_color_inherits_parent) state.color orelse parent_ua_text orelse cascade.systemRgb(.canvas_text, .light) else cascade.systemRgb(.button_text, style.color_scheme.?))
                    else if (horizontal_rule and !computed.text_color_inherits_parent)
                        cascade.Color{ .r = 128, .g = 128, .b = 128 }
                    else
                        state.color;
                    const parent_ws = state.ws;
                    state.ws = style.white_space orelse if (dom.eq(tag, "pre")) .pre else state.ws;
                    state.computed = computed;
                    state.computed.style.color = state.color;
                    state.computed.style.white_space = state.ws;
                    if (standards_body and dom.eq(tag, "p")) {
                        try paragraphDefaults(&style, computed);
                        state.computed.style.margin_top = style.margin_top;
                        state.computed.style.margin_bottom = style.margin_bottom;
                    }
                    if (standards_body and dom.eq(tag, "body")) {
                        body_flow = try BodyFlow.fromStyle(style, options.width);
                        body_background = style.background_color;
                        states[i] = state;
                        continue;
                    }
                    if (standards_body and dom.eq(tag, "html")) {
                        states[i] = state;
                        continue;
                    }
                    if (standards_body and (body_flow == null or (body_index != null and !isDescendant(doc, i, body_index.?))))
                        return error.UnsupportedBodyGeometryDocument;
                    if (is_flex) {
                        anonymous_body = null;
                        if (unproved_direction) return error.UnsupportedTextDirection;
                        if (nested_flex_holder == null and (marginIsNegative(style.margin_left) or marginIsNegative(style.margin_right)))
                            return error.UnsupportedFlexContainer;
                        const owner = try addPlan(plans, &count, i, state, false, style);
                        if (is_grid) {
                            plans[owner].grid_template = try mapGridTemplate(variable_storage.allocator(), style, standards_body and receipt != null and position == .static);
                            plans[owner].flow_parent = grid_holder;
                            plans[owner].owned_zero_offset_grid = zero_offset_relative_grid;
                            if (zero_offset_relative_grid) state.positioned_parent = owner;
                            if (nested_column_subgrid) {
                                const parent = grid_parent.?;
                                if (node.parent == null or plans[parent].id != node.parent.? + 1 or plans[parent].grid_template == null)
                                    return error.UnsupportedGridScope;
                                plans[owner].flex_item = true;
                                plans[owner].grid_owner = parent;
                                plans[owner].grid_item = try mapGridItem(style, plans[parent].style);
                            }
                            state.owner = null;
                            state.grid_parent = owner;
                        } else {
                            plans[owner].flex_row = try mapFlexRow(style);
                            state.admitted_flex_parent = owner;
                            if (nested_flex_item or max_content_toolbar or fixed_intrinsic_flex) {
                                plans[owner].flex_item = true;
                                plans[owner].max_content_toolbar = max_content_toolbar;
                                plans[owner].fixed_intrinsic_flex = fixed_intrinsic_flex;
                                plans[owner].admitted_flex_owner = admitted_flex_owner;
                                plans[owner].flex_main_scrollable = false;
                            }
                            if (fixed_flex_holder) |parent| {
                                plans[owner].fixed_nested_row = plans[parent].id != fixed_subtree_node.? + 1;
                                plans[owner].flow_parent = parent;
                                state.owner = null;
                            }
                            if (capped_flex_holder) |parent| {
                                plans[owner].capped_nested_row = true;
                                plans[owner].flow_parent = parent;
                                state.owner = null;
                            }
                            if (nested_flex_holder) |parent| {
                                plans[owner].flow_parent = parent;
                                plans[owner].fit_auto_scroll = fit_auto_scroll;
                                state.owner = null;
                            }
                            if (anchor_flex_holder) |parent| {
                                plans[owner].flow_parent = parent;
                                plans[owner].proven_nav_row = true;
                                state.owner = null;
                                state.within_flex_item = false;
                            }
                            if (owned_intrinsic_inner) {
                                plans[owned_flex_chain.?].owned_intrinsic_row = true;
                                plans[owner].owned_intrinsic_inner = true;
                                plans[owner].flow_parent = state.owner orelse return error.UnsupportedFlexItem;
                                state.owner = null;
                                state.owned_auto_flex_host = null;
                                state.within_flex_item = false;
                            }
                            if (primary_flex_holder) |parent| {
                                plans[owner].flow_parent = parent;
                                plans[owner].primary_flex_row = true;
                                state.owner = null;
                                state.within_flex_item = false;
                            }
                        }
                        state.flex_parent = true;
                        states[i] = state;
                        continue;
                    }
                    const nested_marker_free_item = if (admitted_flex_owner) |owner|
                        (plans[owner].flex_item or plans[owner].owned_intrinsic_inner) and plans[owner].flex_row != null and
                            plans[owner].style.list_style == .none and dom.eq(tag, "li") and style.list_style == .none
                    else
                        false;
                    const primary_flex_heading = if (admitted_flex_owner) |parent|
                        plans[parent].primary_flex_row and isAny(tag, &.{ "h1", "h2", "h3", "h4", "h5", "h6" })
                    else
                        false;
                    if (flex_item and (marginIsNegative(style.margin_left) or marginIsNegative(style.margin_right) or
                        (!isAny(tag, &.{ "div", "section", "article", "main", "header", "footer", "nav", "aside", "span", "p", "a" }) and !(grid_item and button) and !nested_marker_free_item and !passive_flex_rule and !primary_flex_heading and !blockified_inline_grid and !inert_legacy_flex_leaf)))
                        return error.UnsupportedFlexItem;
                    var href: ?[]const u8 = null;
                    const local_anchor = prefs.navigation_links and dom.eq(tag, "a");
                    // A fixed scripts-off snapshot may paint a passive
                    // anchor with proved author color/decoration, but never
                    // issues a navigation action for this profile. An HTML
                    // link without those rules still has UA color/underline.
                    const passive_anchor = fixed_graphic_anchor != null or (fixed_stock_interaction and !prefs.navigation_links and dom.eq(tag, "a") and
                        node_attrs.href != null and !node_attrs.duplicate_href and !generated.active() and
                        (style.text_decoration_line == .none or sole_inline_picture != null) and style.color != null and
                        (flex_item or style.display == .block or inline_bands_anchor));
                    if (local_anchor and node_attrs.href != null) {
                        if (node_attrs.duplicate_href) return error.DuplicateAnchorHref;
                        if (state.owner != null or (!flex_item and (style.display != .block or !isDirectBodyChild(doc, i, body_index))) or
                            style.text_decoration_line != .none or style.color == null or generated.active())
                            return error.UnsupportedNavigationLinkStyle;
                        href = try link_target.admittedHref(indexes[i].element.?.attributes);
                    }
                    if (horizontal_rule) try horizontalRuleDefaults(&style, computed.font_px);
                    const inline_break = dom.eq(tag, "br");
                    const plain_list = isAny(tag, &.{ "ul", "ol" }) and style.list_style == .none;
                    if (dom.eq(tag, "li") and (style.list_style == .disc or style.list_style == .circle or style.list_style == .decimal or style.list_style == .square) and style.display == null)
                        return error.UnsupportedListMarkerPaint;
                    const marker_free_item = dom.eq(tag, "li") and style.list_style == .none;
                    if (plain_list) {
                        // Explicit own box resets cover the browser's list
                        // margins/indent; bare UA list defaults remain outside.
                        if (!standards_body or style.display != .block or style.margin_top == null or style.margin_bottom == null or
                            style.margin_left == null or style.margin_right == null or style.padding_top == null or style.padding_bottom == null or
                            style.padding_left == null or style.padding_right == null or
                            !isDirectBodyChild(doc, i, body_index) or state.owner != null or generated.active())
                            return error.UnsupportedMarkerFreeListScope;
                    }
                    if (marker_free_item and !nested_marker_free_item and (!standards_body or state.owner == null or node.parent == null or
                        !isAny(doc.nodes[node.parent.?].value, &.{ "ul", "ol" }) or
                        plans[state.owner.?].style.list_style != .none or generated.active()))
                        return error.UnsupportedMarkerFreeListScope;
                    const nested_parent: ?usize = if (state.owner) |owner| parent: {
                        const parent_tag = if (node.parent) |parent| doc.nodes[parent].value else break :parent null;
                        const owner_style = plans[owner].style;
                        if ((owner_style.float orelse .none) != .none) break :parent null;
                        if (!standards_body or unproved_direction or state.button or (button and !container_button) or flex_item or (state.within_flex_item and !ordinary_flex_descendant) or
                            position.outOfFlow() or (if (fixed_subtree_node != null and plans[owner].id == fixed_subtree_node.? + 1)
                            false
                        else
                            (owner_style.position orelse cascade.Position.static).outOfFlow() or
                                (if (owner_style.z_index) |z| z == .level else false)) or
                            opacity != 1 or (owner_style.opacity orelse 1) != 1 or
                            hasTranslation(style) or hasTranslation(owner_style) or
                            generated.active() or generated_scope_count != 0 or plans[owner].id != node.parent.? + 1 or
                            (!normalBlockTag(parent_tag) and !(receipt != null and attrs == null and dom.eq(parent_tag, "noscript")) and !plans[owner].flow_root and !marker_free_item) or (owner_style.display != null and owner_style.display != .block) or
                            !(normalBlockTag(tag) or ordinary_heading or dom.eq(tag, "p") or style.display == .block or marker_free_item) or
                            marginIsNegative(style.margin_bottom))
                            break :parent null;
                        break :parent owner;
                    } else null;
                    // Headings have UA-local size and bold. Admit only when
                    // their own authored style replaces both, not when values
                    // are merely copied from an authored ancestor.
                    if (trusted and heading and (style.font_size == null or !computed.font_weight_authored))
                        return error.UnsupportedTrustedHeadingDefaults;
                    // Other UA text effects (list markers, italics, decorations,
                    // alternate baselines) do not yet participate in this path.
                    if (trusted and !inert_legacy_flex_leaf and !blockified_inline_grid and !closed_select and !heading and !relative_bold and !local_anchor and !passive_anchor and !inline_underline_anchor and !body_fallback and !plain_list and !marker_free_item and !isAny(tag, &.{ "div", "section", "main", "article", "header", "footer", "aside", "nav", "p", "span", "button", "br", "hr" }))
                        return error.UnsupportedTrustedTypographyElement;
                    if (button and (style.width == null or fixedHeight(style.height) == null)) {
                        if (trusted) return error.UnsupportedTrustedControlTypography;
                        if (style.font_family != null) return error.UnsupportedFontFamilyMetrics;
                        if ((style.font_weight orelse 400) != 400) return error.UnsupportedFontWeightMetrics;
                    }
                    if (button and state.button) return error.NestedButton;
                    if (direct_body_inline and !generated.active() and
                        (style.display == null or style.display == .inline_box) and !hasBoxStyle(style))
                    {
                        const owner = try bodyInlinePlan(plans, &count, &anonymous_body, i, if (node.parent) |p| states[p] else fragment_state);
                        const strut = if (node.parent) |p| states[p].computed else fragment_state.computed;
                        try compatibleTextRun(strut, computed);
                        if (state.ws != parent_ws or
                            (state.computed.style.overflow_wrap orelse .normal) != (plans[owner].style.overflow_wrap orelse .normal))
                            return error.UnsupportedNestedStyle;
                        state.owner = owner;
                    } else if (inline_break) {
                        if (state.owner == null or hasBoxStyle(style) or style.display == .block) return error.UnsupportedElement;
                    } else if (body_fallback or button or horizontal_rule or flex_item or href != null or position != .static or terminal_block_height_64 != null or isAny(tag, &.{ "p", "pre", "h1", "h2", "h3", "h4", "h5", "h6", "li" }) or
                        nested_parent != null or
                        (trusted and standards_body and state.owner == null and !generated.active() and
                            isDirectBodyChild(doc, i, body_index) and normalBlockTag(tag) and style.display == null and hasOnlyInlineChildren(doc, i)) or
                        (standards_body and state.owner == null and !generated.active() and
                            isDirectBodyChild(doc, i, body_index) and normalBlockTag(tag) and
                            (style.display == null or style.display == .block) and hasOrdinaryBlockChildren(doc, i)) or
                        (state.owner == null and ((trusted and standards_body and style.display == .block) or (hasBoxStyle(style) and
                            (style.display == .block or (standards_body and normalBlockTag(tag)) or isAny(tag, &.{ "div", "section", "article", "main", "header", "footer" }))))))
                    {
                        if ((position == .relative or position == .sticky) and !isDirectBodyChild(doc, i, body_index) and nested_parent == null)
                            return error.UnsupportedPositionContainingBlock;
                        if (isDirectBodyChild(doc, i, body_index)) {
                            // In-flow inline controls and out-of-flow boxes
                            // need a richer inline fragment/paint model before
                            // they can share an anonymous text line.
                            if (anonymous_body != null and ((button and style.display != .block) or position.outOfFlow()))
                                return error.UnsupportedBodyAnonymousLine;
                            anonymous_body = null;
                        }
                        if (state.button or (state.owner != null and nested_parent == null)) return error.NestedLayoutBlock;
                        // This compositor does not collapse adjacent vertical margins.
                        // Require explicit zero for descendants with UA block margins.
                        if (generated_scope_count != 0 and (hasVerticalMargin(style) or
                            (isAny(tag, &.{ "p", "pre", "h1", "h2", "h3", "h4", "h5", "h6", "li" }) and !nested_marker_free_item and
                                (style.margin_top == null or style.margin_bottom == null))))
                            return error.UnsupportedGeneratedBox;
                        if (requiresHeightFlow(style) and !grid_item and !flex_ratio and nested_parent == null and !position.outOfFlow() and !isDirectBodyChild(doc, i, body_index))
                            return error.UnsupportedHeightScope;
                        if (complexMargin(style) and !flex_auto_margin and !flex_auto_block and nested_parent == null and !position.outOfFlow() and !isDirectBodyChild(doc, i, body_index))
                            return error.UnsupportedMarginContainingBlock;
                        if (standards_body and ((hasVerticalMargin(style) and !flex_item and !position.outOfFlow() and ((nested_parent == null and !isDirectBodyChild(doc, i, body_index)) or
                            (button and style.display != .block))) or
                            (isAny(tag, &.{ "p", "pre", "h1", "h2", "h3", "h4", "h5", "h6", "li" }) and !nested_marker_free_item and
                                (style.margin_top == null or style.margin_bottom == null))))
                            return error.UnsupportedBodyMarginCollapse;
                        if (standards_body and !position.outOfFlow() and (marginIsNegative(style.margin_left) or marginIsNegative(style.margin_right)))
                            return error.UnsupportedBodyGeometryOverflow;
                        state.button = button;
                        state.disabled = button and indexes[i].element.?.disabled;
                        state.owner = try addPlan(plans, &count, i, state, button, style);
                        plans[state.owner.?].orthogonal_overlay = clipped_before;
                        plans[state.owner.?].terminal_block_height_64 = terminal_block_height_64;
                        plans[state.owner.?].owned_flex_stack = owned_flex_stack;
                        if (closed_select) {
                            const label = try closedSelectLabel(doc, indexes, i);
                            var option_generated: GeneratedBoxes = .{};
                            const option_style = try compute(sheet, doc, indexes, label.option, computed, variable_storage.allocator(), allocator, implied_shell, &option_generated, null);
                            if (option_generated.active() or option_generated.first_letter != null or hiddenVisibility(option_style.style) or
                                option_style.style.display == .none or
                                (option_style.style.color != null and !std.meta.eql(option_style.style.color, style.color)) or
                                (option_style.style.text_transform orelse .none) != .none or option_style.style.direction == .rtl or
                                option_style.font_px != computed.font_px or !std.meta.eql(option_style.style.font_family, computed.style.font_family) or
                                weightFor(option_style) != weightFor(computed))
                                return error.UnsupportedClosedSelectLabelStyle;
                            if (languageAttribute(indexes[label.option].element.?, false)) |language|
                                state.english_default_latin = state.english_default_latin and englishDefaultLatin(language);
                            for (indexes[label.option].element.?.attributes) |attribute| {
                                if (dom.eq(attribute.name, "xml:lang")) state.english_default_latin = false;
                            }
                            state.select_label = label.raw;
                            state.select_subtree = true;
                            plans[state.owner.?].closed_select = true;
                        }
                        plans[state.owner.?].first_letter = generated.first_letter;
                        plans[state.owner.?].flow_parent = nested_parent;
                        // Inline-size containment independently formats children,
                        // without replacing the author-computed display value.
                        plans[state.owner.?].flow_root = is_flow_root or sizeContainer(style);
                        plans[state.owner.?].overflow_hidden_bfc = hidden_bfc;
                        plans[state.owner.?].clipped_initial_indent = clipped_initial_indent;
                        plans[state.owner.?].clipped_control_label = clipped_control_label;
                        if (clipped_control_label) for (element.attributes) |attribute| {
                            if (!dom.eq(attribute.name, "aria-label")) continue;
                            const control = &plans[state.owner.?];
                            // An empty author name falls back to descendant
                            // text; do not erase that text or its action name.
                            if (dom.trim(attribute.value).len != 0) {
                                if (control.clipped_action_name != null) return error.UnsupportedClippedActionLabel;
                                control.clipped_action_name = attribute.value;
                            }
                        };
                        plans[state.owner.?].paint_containment = paint_containment;
                        plans[state.owner.?].auto_visibility = auto_visibility;
                        plans[state.owner.?].intrinsic_height = if (style.contain_intrinsic_height) |intrinsic|
                            intrinsic.fallback_px orelse 0
                        else
                            0;
                        if (sizeContainer(style)) {
                            const sizing = if (container_stage) |*active| active else unreachable;
                            const flow = body_flow orelse return error.UnprovenContainerFrame;
                            if (flex_item or grid_item or is_multicol or
                                button or generated.active() or generated.first_letter != null or
                                (style.container_type == .size and options.padding != 0) or
                                (style.width == null or switch (style.width.?) {
                                    .px, .fractional_px, .fractional_percent => false,
                                    else => true,
                                }))
                                return error.UnprovenContainerFrame;
                            const owner = state.owner.?;
                            const plan = plans[owner];
                            const containing: @FieldType(layout.IndependentInlineScope, "containing") = if (nested_parent) |direct| nested: {
                                const parent_host = measured_parent orelse return error.UnprovenContainerFrame;
                                if (direct != parent_host.width.flow_index or style.width.? != .px)
                                    return error.UnprovenContainerFrame;
                                break :nested .{ .solved_parent = parent_host.width };
                            } else if (isDirectBodyChild(doc, i, body_index))
                                .{ .initial_containing_block_px = flow.width }
                            else
                                return error.UnprovenContainerFrame;
                            const authored = layout.Block{
                                .id = plan.id,
                                .text = "",
                                .flow_root = true,
                                .flow_parent = nested_parent,
                                .content_width = if (style.width.? == .px) style.width.?.px else null,
                                .fractional_width = fractionalWidth(style.width),
                                .content_height = fixedHeight(style.height),
                                .relative_height = percentHeight(style.height),
                                .min_width = try widthBound(style.min_width),
                                .max_width = try widthBound(style.max_width),
                                .padding = paddingFor(style, 0) orelse .{},
                                .percent_padding = percentagePaddingFor(style),
                                .min_height = heightBound(style.min_height),
                                .max_height = heightBound(style.max_height),
                                .stretch = stretchFor(style),
                                .margin = .{ .left = nonPercentMargin(style.margin_left), .right = nonPercentMargin(style.margin_right) },
                                .percent_margin = .{ .left = marginPercent(style.margin_left), .right = marginPercent(style.margin_right) },
                                .auto_margin = .{ .left = marginIsAuto(style.margin_left), .right = marginIsAuto(style.margin_right) },
                                .box_sizing = if (style.box_sizing == .border_box) .border_box else .content_box,
                                .border_edges = if (plan.border_edges) |edges| edges.widths() else null,
                                .border_width = style.border_width orelse 0,
                            };
                            const witness = (try layout.measureIndependentInline(authored, .{
                                .generation = sizing.generation,
                                .flow_index = owner,
                                .containing = containing,
                                .ordinary_unfragmented_no_scrollbar = true,
                            })) orelse return error.UnprovenContainerFrame;
                            try sizing.addHost(.{
                                .source_node = i,
                                .width = witness,
                                .block = if (style.container_type == .size) try measureDefiniteContainerBlock(authored) else null,
                            });
                        }
                        if (is_multicol) plans[state.owner.?].columns = try mapColumns(style, computed.font_px);
                        plans[state.owner.?].flex_item = flex_item;
                        plans[state.owner.?].admitted_flex_owner = admitted_flex_owner;
                        if (flex_item and !grid_item) {
                            const flow_direction = if (node.parent) |parent| states[parent].computed.style.flex_direction orelse .row else .row;
                            const main_overflow = if (flow_direction == .column or flow_direction == .column_reverse) overflow_y else overflow_x;
                            plans[state.owner.?].flex_main_scrollable = main_overflow.scrollable();
                        }
                        if (grid_parent) |parent| {
                            if (plans[parent].grid_template == null) return error.UnsupportedGridScope;
                            plans[state.owner.?].grid_item = try mapGridItem(style, plans[parent].style);
                            plans[state.owner.?].grid_owner = parent;
                            plans[state.owner.?].grid_item_at_start = plans[parent].grid_template.?.justify_items_at_start;
                        }
                        plans[state.owner.?].navigation_href = href;
                        plans[state.owner.?].inline_svg_child = sole_inline_picture;
                        plans[state.owner.?].fixed_block_svg = fixed_graphic_anchor != null;
                        plans[state.owner.?].blockified_grid_text = blockified_inline_grid;
                        plans[state.owner.?].blockified_legacy_inline_atomic = blockified_inline_block;
                        plans[state.owner.?].passive_flex_rule = passive_flex_rule;
                        plans[state.owner.?].positioned_parent = position_parent;
                        plans[state.owner.?].static_position_parent = static_position_parent;
                        plans[state.owner.?].inline_static_block_start = inline_static_block_start;
                        if (position == .relative or position.outOfFlow()) state.positioned_parent = state.owner;
                        state.owned_auto_flex_host = if (!flex_item) owned_flex_chain else null;
                        if (state.owned_auto_flex_host) |host| plans[host].owned_intrinsic_row = true;
                        state.within_flex_item = flex_item or state.owned_auto_flex_host != null;
                        if (standards_body and receipt != null and trusted and container_stage == null and
                            options.padding == 0 and options.gap == 0 and options.scroll_y == 0 and
                            !prefs.navigation_links and !prefs.plain_root_wheel and !is_float and !clear and
                            !is_flow_root and !flex_item and !grid_item and nested_parent == null and
                            position == .static and dom.eq(tag, "div") and isDirectBodyChild(doc, i, body_index) and
                            !generated.active() and generated.first_letter == null and generated_scope_count == 0 and
                            AtomicInlineStage.structure(doc, i))
                        {
                            if (inline_atom_count == inline_atom_rows.len) return error.InputLimit;
                            const atom_row = try proof_storage.allocator().create(AtomicInlineStage);
                            if (try atom_row.prepare(state.owner.?, i, doc, indexes, sheet, computed, implied_shell, variable_storage.allocator(), allocator, prefs.text_metrics.?, loaded_ahem)) {
                                plans[state.owner.?].style.height = .{ .px = atom_row.height };
                                inline_atom_rows[inline_atom_count] = atom_row;
                                inline_atom_count += 1;
                                // All original descendants were checked against
                                // real stylesheet and inline winners in prepare.
                                state.paint_clipped = true;
                            }
                        }
                    } else if (style.text_decoration_line == .underline and !inline_underline_anchor) {
                        return error.UnsupportedTextDecorationScope;
                    } else if (opacity != 1) {
                        return error.UnsupportedOpacityGroup;
                    } else if (inline_bands_anchor) {
                        const owner = state.owner.?;
                        const before = ownerComputed(plans[owner], states, if (body_index) |b| states[b] else fragment_state);
                        try compatibleTextRun(before, computed);
                        if (weightFor(before) != weightFor(computed) or before.style.direction == .rtl or computed.style.direction == .rtl)
                            return error.UnsupportedInlineBandScope;
                    } else if (hasBoxStyle(style)) {
                        return error.UnsupportedDimensionTarget;
                    } else if (state.owner) |owner_index| {
                        if (trusted) {
                            compatibleTextRun(ownerComputed(plans[owner_index], states, if (body_index) |body| states[body] else fragment_state), computed) catch {
                                const plan = plans[owner_index];
                                if (!standards_body or !dom.eq(tag, "span") or plan.anonymous_body or plan.block or
                                    plan.flex_item or plan.flow_parent != null or plan.navigation_href != null or
                                    node.parent == null or plan.id != node.parent.? + 1 or
                                    plan.style.text_decoration_line == .underline or (state.ws orelse .normal) != .normal)
                                    return error.UnsupportedMixedFontRun;
                                state.mixed_size = true;
                            };
                        } else {
                            if (style.font_family != null) return error.UnsupportedFontFamilyMetrics;
                            if ((style.font_weight orelse 400) != 400) return error.UnsupportedFontWeightMetrics;
                        }
                        if (style.display == .block or state.ws != parent_ws or
                            (state.computed.style.overflow_wrap orelse .normal) != (plans[owner_index].style.overflow_wrap orelse .normal))
                            return error.UnsupportedNestedStyle;
                    }
                }
            }
        } else if (!state.hidden and node.kind == .text and state.owner == null) {
            const significant = dom.trim(node.value).len != 0 or state.ws == .pre or state.ws == .pre_wrap or state.ws == .break_spaces or
                (state.ws == .pre_line and std.mem.indexOfAny(u8, node.value, "\r\n") != null);
            if (standards_body and trusted and anonymous_body != null and isDirectBodyChild(doc, i, body_index)) {
                state.owner = anonymous_body;
            } else if (significant) {
                if (generated_scope_count != 0) return error.UnsupportedGeneratedBox;
                if (flex_item) {
                    const parent = node.parent orelse return error.UnsupportedFlexAnonymousItem;
                    // A single source text node becomes one untargetable
                    // anonymous flex item with inherited text, not the host's
                    // width, padding, positioning or flex alignment properties.
                    if (!trusted or !fixed_stock_interaction or grid_item or unproved_direction or
                        state.within_flex_item or (state.ws orelse .normal) != .normal or
                        state.computed.style.text_decoration_line == .underline)
                        return error.UnsupportedFlexAnonymousItem;
                    const row = try mapFlexRow(state.computed.style);
                    // In this measured-font profile a trailing label can
                    // wrap, but unimplemented shaping must not determine
                    // the x position of any other box or group alignment.
                    if (row.direction != .row or row.justify != .start or row.wrap or row.alignment == .baseline)
                        return error.UnsupportedFlexAnonymousItem;
                    for (doc.nodes[parent + 1 ..], parent + 1..) |other, j| {
                        if (!isDescendant(doc, j, parent)) break;
                        if (other.parent != @as(u16, @intCast(parent)) or j == i) continue;
                        if ((other.kind == .text and dom.trim(other.value).len != 0) or (j > i and other.kind == .element))
                            return error.UnsupportedFlexAnonymousItem;
                    }
                    const owner = try addPlan(plans, &count, i, state, false, .{
                        .direction = state.computed.style.direction,
                        .text_align = state.computed.style.text_align,
                        .text_align_last = state.computed.style.text_align_last,
                    });
                    plans[owner].flex_item = true;
                    plans[owner].anonymous_flex_text = true;
                    plans[owner].admitted_flex_owner = admitted_flex_owner;
                    state.owner = owner;
                } else if (standards_body) {
                    if (!trusted or !isDirectBodyChild(doc, i, body_index)) return error.UnsupportedBodyAnonymousLine;
                    state.owner = try bodyInlinePlan(plans, &count, &anonymous_body, i, state);
                } else state.owner = try addPlan(plans, &count, i, state, false, .{});
            }
        }
        states[i] = state;
    }

    if (standards_body and !body_seen) return error.UnsupportedBodyGeometryDocument;
    while (generated_scope_count != 0) {
        generated_scope_count -= 1;
        const scope = generated_scopes[generated_scope_count];
        if (scope.after) |style| try addGeneratedPlan(plans, &count, scope.index, true, style);
    }

    const body_strut = if (body_index) |body| states[body] else fragment_state;
    if (detached_root) |root| {
        if (count != 0 or body_background != null or planBodyCouldPaint(body_strut.computed.style))
            return error.UnsupportedPositionContainingBlock;
        _ = try addPlan(plans, &count, root.index, states[root.index], false, root.style);
    }
    var containing_rtl: [layout.max_blocks]bool = @splat(false);
    var observed_rtl = explicit_rtl_attribute or body_strut.computed.style.direction == .rtl;
    for (states) |state| {
        observed_rtl = observed_rtl or (!state.hidden and state.computed.style.direction == .rtl);
    }
    for (plans[0..count], 0..) |plan, pi| {
        containing_rtl[pi] = if (plan.flow_parent) |parent|
            plans[parent].style.direction == .rtl
        else
            body_strut.computed.style.direction == .rtl;
        if (plan.style.direction != .rtl and !containing_rtl[pi]) continue;
        observed_rtl = true;
        const tag = if (!plan.anonymous_body and !plan.generated and plan.id > 0) doc.nodes[plan.id - 1].value else "div";
        if (!rtl_profile or unproved_direction or plan.generated or plan.block or plan.navigation_href != null or
            (!normalBlockTag(tag) and !dom.eq(tag, "p")) or
            plan.flex_row != null or plan.flex_item or plan.grid_template != null or plan.columns != null or
            plan.first_letter != null or plan.positioned_parent != null or
            (plan.style.position orelse .static) != .static or (plan.style.float orelse .none) != .none or
            (plan.style.clear orelse .none) != .none or hasTranslation(plan.style) or plan.style.aspect_ratio != null or
            fractionalWidth(plan.style.width) != null or
            (plan.white_space != .normal and plan.white_space != .nowrap and plan.white_space != .pre_line) or
            (plan.style.overflow_x orelse .visible) != .visible or (plan.style.overflow_y orelse .visible) != .visible)
            return error.UnsupportedTextDirection;
    }
    if (observed_rtl and (!rtl_profile or body_strut.computed.style.width != null or
        body_strut.computed.style.min_width != null or body_strut.computed.style.max_width != null))
        return error.UnsupportedTextDirection;
    for (doc.nodes, states, 0..) |node, state, ni| {
        if (state.hidden or !observed_rtl or node.kind != .element) continue;
        // HTML dir on a non-block establishes a bidi isolate even when
        // its resolved CSS direction agrees with the parent. Reject this
        // independently of whether a layout owner was materialized.
        const inline_scope = state.computed.style.display == .inline_box or
            (state.computed.style.display != .block and
                !normalBlockTag(node.value) and !isAny(node.value, &.{ "html", "body", "p" }));
        if (inline_scope) for (indexes[ni].element.?.attributes) |attr| {
            if (dom.eq(attr.name, "dir")) return error.UnsupportedTextDirection;
        };
        if (state.owner) |owner| {
            if (plans[owner].style.direction == .rtl and
                (state.computed.style.direction != .rtl or state.mixed_size))
                return error.UnsupportedTextDirection;
            if (plans[owner].style.direction != .rtl and state.computed.style.direction == .rtl)
                return error.UnsupportedTextDirection;
        }
    }
    // Group source text by layout block in order. Supported HTML nesting
    // guarantees ordered, contiguous owners; reject before crossing owners.
    const blocks = try allocator.create([layout.max_blocks]layout.Block);
    defer allocator.destroy(blocks);
    var inline_underline_runs: ?[]?InlineUnderline = null;
    const geometry = try allocator.create([layout.max_blocks]layout.Box);
    defer allocator.destroy(geometry);
    var spans: [layout.max_blocks]Span = @splat(.{});
    var nested_owner: [layout.max_blocks]bool = @splat(false);
    var detached_owner: [layout.max_blocks]bool = @splat(false);
    for (plans[0..count]) |plan| {
        if (plan.flow_parent) |parent| nested_owner[parent] = true;
        if (plan.style.position == .absolute) if (plan.positioned_parent) |parent| {
            detached_owner[parent] = true;
        };
    }
    // A zero entry means the strut's own face/weight. Absolute byte
    // indexing preserves the single normalized run shared by layout and paint.
    var inline_weights: ?[]f64 = null;
    const MixedRun = struct { start: usize, end: usize, computed: *const cascade.Computed };
    var mixed_runs: [layout.max_blocks]?MixedRun = @splat(null);
    var active: ?usize = null;
    for (doc.nodes, 0..) |node, i| {
        const state = states[i];
        const line_break = node.kind == .element and dom.eq(node.value, "br");
        const select_label = state.select_label;
        const value = select_label orelse node.value;
        if (state.hidden or state.paint_clipped or (state.select_subtree and select_label == null) or
            (node.kind != .text and !line_break and select_label == null)) continue;
        const owner = state.owner orelse continue;
        // Whitespace-only anonymous runs between child block boxes don't
        // generate a line in collapsing modes. Skip them before advancing
        // the owner cursor; significant or preserved text still fails closed.
        if ((nested_owner[owner] or (detached_owner[owner] and spans[owner].len == 0)) and !line_break and
            (plans[owner].white_space == .normal or plans[owner].white_space == .nowrap))
        {
            for (node.value) |ch| {
                if (!whitespace(ch)) break;
            } else continue;
        }
        if (active != owner) {
            if (active) |prior| {
                if (owner < prior) return error.NestedLayoutBlock;
                next.used += spans[prior].len;
            }
            active = owner;
            spans[owner].start = next.used;
        }
        // The owner contributes its own strut even when all text is inside
        // a descendant that overrides line-height.
        const owner_computed = ownerComputed(plans[owner], states, body_strut);
        if (line_break) {
            if (trusted) {
                // An unstyled inline break contributes the owning strut, not
                // a new glyph run. A changed strut is still outside scope.
                compatibleTextRun(owner_computed, state.computed) catch return error.UnsupportedTrustedLineBreak;
                if (weightFor(owner_computed) != weightFor(state.computed) or
                    plans[owner].block or plans[owner].flex_item or plans[owner].navigation_href != null)
                    return error.UnsupportedTrustedLineBreak;
                spans[owner].forced_break = true;
            } else {
                try requireTextMetrics(owner_computed, options);
                try requireTextMetrics(state.computed, options);
            }
            spans[owner].pending = false;
            try emitByte(next.labels[next.used..], &spans[owner], '\n');
        } else {
            const start = next.used + spans[owner].len;
            const old_pending = spans[owner].pending;
            const old_weight = spans[owner].pending_weight;
            try normalize(next.labels[next.used..], &spans[owner], value, if (select_label != null) .normal else plans[owner].white_space, attrs != null, prefs.html_character_reference);
            if (plans[owner].inline_underline_anchor) |anchor| if (node.parent == anchor) {
                const end = next.used + spans[owner].len;
                const first = start + @as(usize, @intFromBool(old_pending and start < end and next.labels[start] == ' '));
                if (first >= end or spans[owner].pending or hiddenVisibility(state.computed.style) or
                    state.computed.font_px != owner_computed.font_px or weightFor(state.computed) != weightFor(owner_computed))
                    return error.UnsupportedInlineUnderlineScope;
                const scopes = inline_underline_runs orelse allocate: {
                    const slots = try variable_storage.allocator().alloc(?InlineUnderline, count);
                    @memset(slots, null);
                    inline_underline_runs = slots;
                    break :allocate slots;
                };
                if (scopes[owner] != null) return error.UnsupportedInlineUnderlineScope;
                const ink = if (state.computed.style.text_decoration_color) |color| switch (color) {
                    .current_color => state.color orelse state.ua_text_color,
                    .rgba => |rgba| rgba,
                } else state.color orelse state.ua_text_color;
                scopes[owner] = .{
                    .start = first - next.used,
                    .end = end - next.used,
                    .color = ink orelse return error.UnsupportedTextDecorationColor,
                    .offset = state.computed.style.text_underline_offset orelse .auto,
                    .thickness = state.computed.style.text_decoration_thickness orelse .auto,
                };
            };
            const previous = if (start == next.used) null else next.labels[start - 1];
            try mapVisualText(next.labels[start .. next.used + spans[owner].len], state.computed.style.text_transform orelse .none, state.turkic_case, previous, state.latin_title_case);
            // The fixed glyph rasterizer has no authored font metrics. Do not
            // return a convincing-looking but wrongly sized text frame.
            if (start != next.used + spans[owner].len) {
                if (trusted) {
                    const end = next.used + spans[owner].len;
                    if (plans[owner].first_letter) |*first| {
                        if (line_break or old_pending or mixed_runs[owner] != null) return error.UnsupportedFirstLetter;
                        const interval = try @import("first_letter_ascii.zig").firstLetter(next.labels[start..end]);
                        if (interval) |range| {
                            if (std.mem.indexOfScalar(u8, next.labels[start + range.start .. start + range.end], ' ') != null)
                                return error.UnsupportedFirstLetter;
                            mixed_runs[owner] = .{ .start = start + range.start, .end = start + range.end, .computed = first };
                            if (first.style.color) |color| try next.appendTextColor(start + range.start, start + range.end, color);
                        }
                    } else if (state.mixed_size) {
                        if (line_break or old_pending or mixed_runs[owner] != null) return error.UnsupportedMixedFontRun;
                        try @import("first_letter_ascii.zig").validateTypography(next.labels[start..end]);
                        mixed_runs[owner] = .{ .start = start, .end = end, .computed = &states[i].computed };
                    } else {
                        try compatibleTextRun(owner_computed, state.computed);
                        const weight = weightFor(state.computed);
                        const owner_weight = weightFor(owner_computed);
                        // The first emitted collapsible space belongs to the
                        // preceding run, not the next visible glyph's weight.
                        const prior_space = old_pending and next.labels[start] == ' ';
                        if (weight != owner_weight or (prior_space and old_weight != owner_weight)) {
                            const entries = inline_weights orelse create: {
                                const allocated = try variable_storage.allocator().alloc(f64, layout.max_text_bytes);
                                @memset(allocated, 0);
                                inline_weights = allocated;
                                break :create allocated;
                            };
                            if (weight != owner_weight) @memset(entries[start..end], weight);
                            if (prior_space) entries[start] = if (old_weight != owner_weight) old_weight else 0;
                        }
                        spans[owner].pending_weight = weight;
                    }
                } else {
                    if (state.computed.font_px != cascade.initial_font_px) return error.UnsupportedFontMetrics;
                    try requireTextMetrics(owner_computed, options);
                    try requireTextMetrics(state.computed, options);
                }
            }
            if (trusted and start == next.used + spans[owner].len and spans[owner].pending and !old_pending)
                spans[owner].pending_weight = weightFor(state.computed);
            if (hiddenVisibility(state.computed.style) != hiddenVisibility(plans[owner].style) and plans[owner].style.text_decoration_line == .underline)
                return error.UnsupportedVisibilityScope;
            const text_color = if (hiddenVisibility(state.computed.style)) cascade.Color{ .r = 0, .g = 0, .b = 0, .a = 0 } else state.color orelse state.ua_text_color;
            if (!std.meta.eql(text_color, plans[owner].color)) {
                try next.appendTextColor(start, next.used + spans[owner].len, text_color);
            }
        }
    }
    if (active) |last| next.used += spans[last].len;
    if (standards_body) {
        var any_vertical_margin = false;
        var anonymous_control_sibling = false;
        var anonymous_line = false;
        var out_of_flow = false;
        for (plans[0..count]) |plan| {
            any_vertical_margin = any_vertical_margin or hasVerticalMargin(plan.style);
            anonymous_control_sibling = anonymous_control_sibling or (plan.block and plan.style.display != .block);
            anonymous_line = anonymous_line or plan.anonymous_body;
            out_of_flow = out_of_flow or (plan.style.position orelse cascade.Position.static).outOfFlow() or (plan.style.float orelse .none) != .none;
        }
        if (anonymous_line and (anonymous_control_sibling or out_of_flow)) return error.UnsupportedBodyAnonymousLine;
        if (any_vertical_margin and anonymous_control_sibling) return error.UnsupportedBodyMarginCollapse;
    }
    const has_scope_sticky = for (plans[0..count]) |plan| {
        if (plan.style.position == .sticky) break true;
    } else false;
    var weights_to_advances: ?[]u32 = null;
    var positioned_runs: [layout.max_blocks]?[]const PositionedAsciiGlyph = @splat(null);
    for (plans[0..count], spans[0..count], blocks[0..count], mixed_runs[0..count], 0..) |plan, span, *block, mixed, plan_index| {
        const intrinsic: ?layout.IntrinsicWidth = if (plan.style.width) |w| switch (w) {
            .min_content => .min_content,
            .max_content => .max_content,
            .fit_content => .fit_content,
            .px, .percent, .stretch, .fractional_px, .fractional_percent => null,
        } else null;
        if (intrinsic != null) {
            if (!standards_body or plan.block or plan.flex_item or
                plan.generated or plan.navigation_href != null or (plan.style.position orelse .static) != .static)
                return error.UnsupportedIntrinsicInlineSize;
            if (plan.grid_template != null) {
                if (plan.style.box_sizing == .border_box) return error.UnsupportedIntrinsicInlineSize;
            } else if (plan.flex_row != null) {
                if (intrinsic.? != .max_content) return error.UnsupportedIntrinsicInlineSize;
            } else if ((plan.style.display != null and plan.style.display != .block) or
                (!trusted and !(nested_owner[plan_index] and intrinsic.? == .fit_content)))
            {
                // Empty ordinary carriers derive the fit from proved child
                // contributions; text leaves still require trusted metrics.
                return error.UnsupportedIntrinsicInlineSize;
            }
        }
        const text = next.labels[span.start..][0..span.len];
        if (!trusted and text.len != 0 and !usedFontFeatures(ownerComputed(plan, states, body_strut)).isNormal())
            return error.UnsupportedFontFeatureScope;
        if (!trusted and text.len > 1 and ownerComputed(plan, states, body_strut).style.font_variant_ligatures == .none)
            return error.UnsupportedFontLigatureScope;
        if (plan.closed_select and text.len == 0) return error.UnsupportedClosedSelectOptions;
        if (plan.overflow_hidden_bfc and ((text.len != 0 and plan.clipped_initial_indent == null) or (nested_owner[plan_index] and !has_scope_sticky)))
            return error.UnsupportedFloatBfcClipping;
        if (plan.navigation_href != null and text.len == 0) return error.EmptyNavigationLinkLabel;
        if (plan.flex_item and text.len != 0 and !trusted) return error.UnsupportedFlexItemMetrics;
        if ((plan.style.opacity orelse 1) != 1 and !trusted and text.len != 0)
            return error.UnsupportedOpacityGroup;
        const allow_breaks = span.forced_break or plan.white_space == .pre or plan.white_space == .pre_wrap or
            plan.white_space == .pre_line or plan.white_space == .break_spaces;
        const metrics: ?*layout.TextMetrics = if (prefs.text_metrics) |provider| metrics: {
            if (text.len == 0) break :metrics null;
            if (plan.block and !plan.clipped_control_label) return error.UnsupportedTrustedControlTypography;
            const stored = try variable_storage.allocator().create(layout.TextMetrics);
            const strut = ownerComputed(plan, states, body_strut);
            // Plain stock text uses a real measured shaping run and a
            // calibrated strut. A qualifying float and a qualifying flex
            // item both establish an independent block formatting context;
            // their former or authored outer display cannot change the
            // baseline/ink placement of a sole direct text child.
            if (provider.position_local_ascii) |position| stock_leaf: {
                const source_index = plan.id - 1;
                const owner = stock_owner: {
                    if (plan.flex_item) {
                        const owner = plan.admitted_flex_owner orelse break :stock_leaf;
                        const host = plans[owner];
                        const row = host.flex_row orelse break :stock_leaf;
                        const outer = plan.blockified_legacy_inline_atomic or plan.style.display == null or plan.style.display == .inline_box or plan.style.display == .block;
                        const ordinary_row = row.direction == .row and !row.wrap and !row.wrap_reverse and row.justify == .start;
                        const fixed_column_leaf = (row.direction == .column or row.direction == .column_reverse) and
                            row.justify == .start and plan.style.width != null and plan.style.width.? == .px and
                            fixedHeight(plan.style.height) != null;
                        if (!outer or (!ordinary_row and !fixed_column_leaf) or
                            row.alignment != .stretch or plan.style.align_self != null)
                            break :stock_leaf;
                        break :stock_owner owner;
                    }
                    // Keep this bounded to proven floated spans in a
                    // definite ordinary owner. The native float solver,
                    // not this text scope, still owns exclusions and clear.
                    if ((plan.style.float orelse .none) == .none or plan.style.display != .block or
                        (plan.style.clear orelse .none) != .none or plan.style.width == null or plan.style.width.? != .px or
                        fixedHeight(plan.style.height) == null)
                        break :stock_leaf;
                    const owner = plan.flow_parent orelse break :stock_leaf;
                    if (plans[owner].flex_row != null or plans[owner].grid_template != null) break :stock_leaf;
                    break :stock_owner owner;
                };
                const host = plans[owner];
                if (!standards_body or receipt == null or
                    plan.grid_item != null or plan.block or plan.generated or plan.first_letter != null or
                    plan.navigation_href != null or plan.closed_select or plan.columns != null or plan.clipped_initial_indent != null or
                    plan.white_space != .normal or mixed != null or allow_breaks or unproved_direction or source_index >= doc.nodes.len or
                    !dom.eq(doc.nodes[source_index].value, "span") or
                    source_index + 1 >= doc.nodes.len or doc.nodes[source_index + 1].parent != @as(u16, @intCast(source_index)) or
                    doc.nodes[source_index + 1].kind != .text or
                    (source_index + 2 < doc.nodes.len and doc.nodes[source_index + 2].parent == @as(u16, @intCast(source_index))) or
                    host.flow_parent != null or !isDirectBodyChild(doc, host.id - 1, body_index) or
                    fixedHeight(host.style.height) == null or
                    plan.style.letter_spacing != null or !usedFontFeatures(strut).isNormal() or
                    (plan.style.position orelse .static) != .static or hasTranslation(plan.style) or
                    plan.style.text_decoration_line == .underline or (plan.style.text_align != null and plan.style.text_align != .start and plan.style.text_align != .left) or
                    plan.style.text_align_last != null or plan.style.text_box_trim != null or
                    (plan.style.overflow_x orelse .visible) != .visible or (plan.style.overflow_y orelse .visible) != .visible or text.len > 96)
                    break :stock_leaf;
                // No ancestor language means the pinned Latin default.
                // Explicit alternate language or XML language remains out
                // of this local provider's shaping proof.
                var ancestor: ?u16 = @intCast(source_index);
                while (ancestor) |n| : (ancestor = doc.nodes[n].parent) {
                    const e = indexes[n].element orelse break :stock_leaf;
                    for (e.attributes) |attr| {
                        if (dom.eq(attr.name, "xml:lang") or
                            (dom.eq(attr.name, "lang") and !englishDefaultLatin(dom.trim(attr.value))))
                            break :stock_leaf;
                    }
                }
                for (text) |c| if (!std.ascii.isAlphabetic(c)) break :stock_leaf;
                const positions = try variable_storage.allocator().alloc(PositionedAsciiGlyph, text.len);
                const shaped = position(provider.ctx, .{
                    .family = strut.style.font_family,
                    .font_px = strut.font_px,
                    .weight = weightFor(strut),
                    .ligatures = strut.style.font_variant_ligatures orelse .normal,
                    .features = usedFontFeatures(strut),
                    .text = text,
                    .measure_positioned_inline_ink = true,
                }, positions) orelse break :stock_leaf;
                if (shaped.face_id != 1 and shaped.face_id != 2) break :stock_leaf;
                const ink = shaped.positioned_inline_ink orelse break :stock_leaf;
                stored.* = try metricsWithLineHeight(strut, shaped);
                const calibrated = measuredAtomicStrut(stored.*) catch break :stock_leaf;
                if (calibrated.above < ink.above or calibrated.below < ink.below)
                    break :stock_leaf;
                for (positions) |slot| if (slot.substitute_glyph != 0) break :stock_leaf;
                stored.calibrated_baseline_64 = calibrated.above;
                positioned_runs[plan_index] = positions;
                break :metrics stored;
            }
            if (provider.position_ascii) |position| {
                const source_index = plan.id - 1;
                // A retained authored zero-alpha line does not affect
                // glyph positioning. Nonzero or contextual ink stays in the
                // old constrained decoration route.
                const no_decoration_ink = plan.style.text_decoration_line != .underline or
                    (if (plan.style.text_decoration_color) |ink| ink == .rgba and ink.rgba.a == 0 else false);
                const bounded_scope = fixed_stock_interaction and fixed_capture_attributes and !unproved_direction and
                    !prefs.recovered_static_html and !prefs.recovered_static_xhtml and
                    !plan.anonymous_body and !plan.generated and source_index < doc.nodes.len and states[source_index].english_default_latin and
                    (text.len >= 2 or !usedFontFeatures(strut).isNormal()) and text.len <= 256 and !allow_breaks and mixed == null and (!plan.flex_item or plan.blockified_grid_text or plan.grid_item_at_start) and
                    plan.columns == null and plan.navigation_href == null and plan.first_letter == null and strut.style.direction != .rtl and
                    no_decoration_ink and
                    (plan.style.text_transform orelse .none) == .none and (plan.style.text_align orelse .start) != .justify and
                    (plan.style.text_align_last orelse .auto) != .justify and ((plan.style.position orelse .static) == .static or plan.clipped_control_label or
                    (source_index < doc.nodes.len and isDirectBodyChild(doc, source_index, body_index) and
                        capturedWrapDefiniteWidth(plan.style) and unshiftedRelativeCapturedText(plan.style))) and !hasTranslation(plan.style);
                const direct_leaf = bounded_scope and source_index + 1 < doc.nodes.len and
                    doc.nodes[source_index + 1].parent == @as(u16, @intCast(source_index)) and
                    doc.nodes[source_index + 1].kind == .text and
                    (source_index + 2 >= doc.nodes.len or doc.nodes[source_index + 2].parent != @as(u16, @intCast(source_index)));
                if (bounded_scope and (plan.closed_select or direct_leaf or plan.inline_bands_anchor != null)) {
                    const positions = try variable_storage.allocator().alloc(PositionedAsciiGlyph, text.len);
                    const font_metrics = position(provider.ctx, .{
                        .family = strut.style.font_family,
                        .font_px = strut.font_px,
                        .weight = weightFor(strut),
                        .letter_spacing_px = strut.style.letter_spacing orelse 0,
                        .ligatures = strut.style.font_variant_ligatures orelse .normal,
                        .features = usedFontFeatures(strut),
                        .text = text,
                        .measure_clip_ink = plan.clipped_initial_indent != null,
                    }, positions) orelse return error.UnsupportedCapturedAsciiShaping;
                    stored.* = try metricsWithLineHeight(strut, font_metrics);
                    positioned_runs[plan_index] = positions;
                    break :metrics stored;
                }
            }
            if (mixed) |run| {
                // A registered fallback glyph may exist only in the styled
                // prefix. For this leaf scope, don't require the base strut
                // to render that prefix a second time at the base size.
                if (provider.punctuation_fallback and !allow_breaks and run.start == span.start and
                    (if (run.computed.style.line_height) |height| height != .normal else false))
                {
                    const remainder = text[run.end - span.start ..];
                    const ascii_suffix = for (remainder) |ch| {
                        if (ch < ' ' or ch > '~') break false;
                    } else true;
                    if (ascii_suffix) {
                        stored.* = try resolveTrustedMetrics(provider, strut, if (remainder.len != 0) remainder else " ", false, loaded_ahem);
                        break :metrics stored;
                    }
                }
            }
            stored.* = try resolveTrustedMetricsWithPunctuation(provider, strut, text, allow_breaks, loaded_ahem, mixed != null);
            break :metrics stored;
        } else null;
        const weights = if (inline_weights) |entries| entries[span.start..][0..span.len] else &.{};
        const advances: []const u32 = override: {
            if (positioned_runs[plan_index]) |positions| {
                for (weights) |weight| if (weight != 0) return error.UnsupportedCapturedAsciiShaping;
                const dense = try variable_storage.allocator().alloc(u32, positions.len);
                for (dense, positions) |*destination, position| destination.* = position.layout_advance_64;
                break :override dense;
            }
            for (weights) |weight| {
                if (weight != 0) break;
            } else break :override &.{};
            if (!standards_body or plan.block or plan.flex_item or plan.navigation_href != null or
                plan.style.text_decoration_line == .underline) return error.UnsupportedMixedFontRun;
            // The admitted weight-only path keeps one line-height/baseline
            // and has no Unicode or shaping-boundary remapping yet.
            for (text) |ch| if (ch < 0x20 or ch > 0x7e) return error.UnsupportedMixedFontRun;
            const storage = weights_to_advances orelse allocate: {
                const memory = try variable_storage.allocator().alloc(u32, next.used);
                weights_to_advances = memory;
                break :allocate memory;
            };
            const used = storage[span.start..][0..span.len];
            @memset(used, 0);
            const owner = metrics.?;
            var run_start: usize = 0;
            while (run_start < text.len) {
                const weight = weights[run_start];
                var run_end = run_start + 1;
                while (run_end < text.len and weights[run_end] == weight) : (run_end += 1) {}
                if (weight != 0) {
                    var computed = ownerComputed(plan, states, body_strut);
                    computed.style.font_weight = weight;
                    const alternate = try resolveTrustedMetrics(prefs.text_metrics.?, computed, text[run_start..run_end], allow_breaks, loaded_ahem);
                    if (owner.face.ascent_64 != alternate.face.ascent_64 or
                        owner.face.descent_64 != alternate.face.descent_64 or
                        owner.line_height_64 != alternate.line_height_64)
                        return error.UnsupportedMixedFontRun;
                    for (run_start..run_end) |j| {
                        const width = alternate.face.advance(text[j]);
                        if (width == 0) return error.UnsupportedMixedFontRun;
                        used[j] = width;
                    }
                    try next.appendInlineGlyphFace(span.start + run_start, span.start + run_end, alternate.face.face_id, null);
                }
                run_start = run_end;
            }
            break :override used;
        };
        const typed_runs: []const layout.InlineMetricRun = if (mixed) |run| mapped: {
            if (metrics == null or advances.len != 0 or allow_breaks or (plan.style.position orelse cascade.Position.static).outOfFlow())
                return error.UnsupportedMixedFontRun;
            const alternate = try variable_storage.allocator().create(layout.TextMetrics);
            alternate.* = resolveTrustedMetricsWithPunctuation(prefs.text_metrics.?, run.computed.*, next.labels[run.start..run.end], false, loaded_ahem, true) catch |err| switch (err) {
                error.UnsupportedFontFamilyMetrics => return error.UnsupportedMixedFontRun,
                else => return err,
            };
            const order = try variable_storage.allocator().alloc(layout.InlineMetricRun, 1);
            const raise_64: i32 = switch (run.computed.style.vertical_align orelse .baseline) {
                .baseline => 0,
                .top, .bottom => return error.UnsupportedVerticalAlign,
                .px => |v| v * layout.subpixels_per_px,
                .px64 => |v| v,
                .middle => middle: {
                    const x: i32 = @intCast(metrics.?.face.x_height_64 orelse return error.UnsupportedVerticalAlign);
                    const ascent: i32 = @intCast(alternate.face.ascent_64);
                    const d: i32 = @intCast(alternate.face.descent_64);
                    break :middle @divFloor(x - ascent + d, 2);
                },
            };
            order[0] = .{ .start = run.start - span.start, .end = run.end - span.start, .metrics = alternate, .raise_64 = raise_64 };
            try next.appendInlineGlyphFace(run.start, run.end, alternate.face.face_id, alternate.font_px);
            next.inline_glyph_faces[next.inline_glyph_face_count - 1].raise_64 = raise_64;
            break :mapped order;
        } else &.{};
        const containing_width: ?u32 = if (plan.flex_item or plan.flow_parent != null or (plan.style.position orelse cascade.Position.static).outOfFlow())
            null
        else if (body_flow) |flow| flow.width else null;
        const fractional_track_leaf = if (plan.admitted_flex_owner) |parent|
            fixed_stock_interaction and plan.flex_item and !plan.block and text.len == 0 and
                (plan.style.position orelse .static) == .static and
                plan.style.width != null and (plan.style.width.? == .fractional_percent or
                (plan.style.width.? == .percent and plan.style.max_width != null and
                    plan.style.max_width.? == .percent and plan.style.max_width.?.percent == 100)) and
                plan.style.box_sizing == .border_box and (if (plan.style.height) |h| h == .px else for (plans[plan_index + 1 .. count]) |child|
            {
                if (child.flow_parent == plan_index) break true;
            } else false) and
                (plan.style.opacity orelse 1) == 1 and !plan.style.hasCornerPaint() and !hasTranslation(plan.style) and
                plan.style.box_shadow == null and plan.style.outline_style == null and !hasBackgroundImage(plan.style) and
                !plan.generated and plan.navigation_href == null and plans[parent].flow_parent != null
        else
            false;
        if ((plan.style.text_box_trim orelse .none) != .none) {
            const font = metrics orelse return error.UnsupportedTextBoxScope;
            const node = plan.id - 1;
            // Fixed, direct Latin text leaf only. Fragmented/inline contexts
            // and nested runs have independently different edge rules.
            if (!fixed_stock_interaction or !fixed_capture_attributes or !standards_body or receipt == null or
                plan.block or plan.flex_item or plan.grid_item != null or plan.columns != null or plan.generated or
                plan.navigation_href != null or plan.first_letter != null or plan.closed_select or mixed != null or allow_breaks or
                plan.clipped_initial_indent != null or plan.inline_svg_line != null or
                (plan.style.position orelse .static) != .static or (plan.style.float orelse .none) != .none or
                (plan.style.overflow_x orelse .visible) != .visible or (plan.style.overflow_y orelse .visible) != .visible or
                (if (plan.style.display) |d| d != .block else node >= doc.nodes.len or
                    !isAny(doc.nodes[node].value, &.{ "h1", "h2", "h3", "h4", "h5", "h6", "p", "div", "pre", "section", "article", "header", "footer" })) or (plan.style.opacity orelse 1) != 1 or
                hasTranslation(plan.style) or plan.style.aspect_ratio != null or
                node + 1 >= doc.nodes.len or doc.nodes[node + 1].kind != .text or
                doc.nodes[node + 1].parent != @as(u16, @intCast(node)) or
                (node + 2 < doc.nodes.len and doc.nodes[node + 2].parent == @as(u16, @intCast(node)))) return error.UnsupportedTextBoxScope;
            const edge = plan.style.text_box_edge orelse cascade.TextBoxEdge{};
            const mode = plan.style.text_box_trim.?;
            if (percentagePaddingFor(plan.style).any()) return error.UnsupportedTextBoxScope;
            // The direct root inline has no intervening container. The
            // owner's own padding/border is outside the line being trimmed.
            const snapped = layout.TextBoxTrim{
                .start = (mode == .start or mode == .both),
                .end = (mode == .end or mode == .both),
                .cap_start = edge.over == .cap,
                .alphabetic_end = edge.under == .alphabetic,
            };
            if (snapped.start or snapped.end) {
                _ = snapped.extents(font.face, font.advanceY()) orelse return error.UnsupportedTextBoxMetrics;
                font.trim = snapped;
            }
        }
        block.* = .{
            .id = plan.id,
            .text = text,
            .font = metrics,
            .inline_advances_64 = advances,
            .inline_metric_runs = typed_runs,
            .blockified_grid_text = plan.blockified_grid_text,
            .clipped_initial_indent = plan.clipped_initial_indent,
            .clipped_control_label = plan.clipped_control_label,
            .inline_grid_line = if (plan.solitary_inline_grid) blk: {
                var parent_strut = body_strut.computed;
                parent_strut.style.letter_spacing = null;
                parent_strut.style.font_variant_ligatures = null;
                const witness = try resolveTrustedMetrics(prefs.text_metrics orelse return error.UnsupportedInlineGridScope, parent_strut, "I", false, loaded_ahem);
                break :blk witness.strutExtents() orelse return error.UnsupportedInlineGridScope;
            } else null,
            .kind = if (plan.block) .control else if (plan.navigation_href != null) .link else .text,
            .ordinary_fit_child = plan.flow_parent != null and !plan.generated and !plan.anonymous_body and plan.replaced_block_size == null and
                plan.svg_picture == null and plan.inline_svg_line == null and plan.first_letter == null and
                !hasTranslation(plan.style) and (plan.style.position orelse .static) == .static and
                (plan.style.display == null or plan.style.display == .block),
            .flow_parent = plan.flow_parent,
            .replaced_block_height_64 = if (plan.replaced_block_size) |dims| dims.height_64 else null,
            .terminal_block_height_64 = plan.terminal_block_height_64,
            .flex_row = plan.flex_row,
            .admitted_flex_owner = plan.admitted_flex_owner,
            .fit_auto_scroll = plan.fit_auto_scroll,
            .flex_main_scrollable = plan.flex_main_scrollable,
            .grid_template = plan.grid_template,
            .grid_item = plan.grid_item,
            .grid_owner = plan.grid_owner,
            .grid_inline_self = if (plan.grid_item != null) try gridSelfAlignment(plan.style.justify_self, true) else null,
            .grid_block_self = if (plan.grid_item != null) try gridSelfAlignment(plan.style.align_self, false) else null,
            .grid_intrinsic_row_leaf = fixed_stock_interaction and plan.grid_item != null and !nested_owner[plan_index] and
                !plan.block and !plan.generated and plan.grid_template == null and plan.flex_row == null and plan.columns == null,
            .grid_fractional_paint_leaf = fixed_stock_interaction and plan.grid_item != null and
                text.len == 0 and !plan.block and plan.navigation_href == null and !plan.generated and
                plan.grid_template == null and plan.flex_row == null and plan.columns == null and
                (plan.style.position orelse .static) == .static and
                (plan.style.opacity orelse 1) == 1 and !hasTranslation(plan.style) and
                !plan.style.hasCornerPaint() and !hasPhysicalBorder(plan.style) and
                plan.style.box_shadow == null and plan.style.outline_style == null and !hasBackgroundImage(plan.style) and
                (plan.style.background_color == null or plan.style.background_color.?.a == 255) and
                (plan.style.overflow_x orelse .visible) == .visible and (plan.style.overflow_y orelse .visible) == .visible,
            .grid_overflow_leaf = plan.grid_item != null and !plan.block and plan.navigation_href == null and !plan.generated and
                (plan.style.opacity orelse 1) == 1 and plan.style.box_shadow == null and
                (plan.style.background_color == null or plan.style.background_color.?.a == 255) and
                (plan.style.overflow_x orelse .visible) == .visible and (plan.style.overflow_y orelse .visible) == .visible,
            .columns = plan.columns,
            .flow_root = plan.flow_root,
            .clip_contained_child_overflow = plan.paint_containment,
            .floating = switch (plan.style.float orelse .none) {
                .none => null,
                .left => .left,
                .right => .right,
            },
            .neutral_float_flow = text.len == 0 and !plan.block and plan.navigation_href == null and
                !plan.generated and !plan.anonymous_body and plan.first_letter == null and
                (plan.style.position orelse .static) == .static and (plan.style.opacity orelse 1) == 1 and
                !hasTranslation(plan.style) and !plan.style.hasCornerPaint() and !hasPhysicalBorder(plan.style) and
                (if (plan.style.background_color) |paint| paint.a == 0 else true),
            .clear_float = switch (plan.style.clear orelse .none) {
                .none => .none,
                .left => .left,
                .right => .right,
                .both => .both,
            },
            .break_before = mapColumnBreak(plan.style.break_before),
            .break_after = mapColumnBreak(plan.style.break_after),
            .avoid_inner_break = mapColumnBreak(plan.style.break_inside) == .avoid_column,
            .transparent_column_text = if (plan.flow_parent != null and plans[plan.flow_parent.?].columns != null and
                !plan.generated and !plan.block and !plan.flex_item and plan.navigation_href == null and
                !plan.flow_root and metrics != null and metrics.?.face.tight_cell_ink and
                plan.style.background_color == null and plan.style.box_shadow == null and !plan.style.hasCornerPaint() and
                (plan.style.position orelse .static) == .static and !hasTranslation(plan.style) and
                (plan.style.opacity orelse 1) == 1 and (plan.style.text_decoration_line orelse .none) == .none and
                plan.style.width == null and plan.style.aspect_ratio == null and
                plan.style.min_width == null and plan.style.max_width == null and
                plan.style.height == null and plan.style.min_height == null and plan.style.max_height == null and
                plan.style.break_before == null and plan.style.break_after == null and plan.style.break_inside == null and
                !hasVerticalMargin(plan.style) and !complexMargin(plan.style) and
                !hasPhysicalBorder(plan.style) and plan.style.border_width == null and
                (plan.style.margin_left == null or nonPercentMargin(plan.style.margin_left) == 0) and
                (plan.style.margin_right == null or nonPercentMargin(plan.style.margin_right) == 0) and
                std.meta.eql(paddingFor(plan.style, options.padding) orelse layout.Insets{}, layout.Insets{}) and
                !percentagePaddingFor(plan.style).any())
                .{
                    .widows = if (plan.style.widows) |value| value.count else 2,
                    .orphans = if (plan.style.orphans) |value| value.count else 2,
                }
            else
                null,
            .column_spanner = (plan.style.column_span orelse .none) == .all,
            .plain_column_slice = fixedHeight(plan.style.height) != null and text.len == 0 and
                !plan.style.hasCornerPaint() and !hasPhysicalBorder(plan.style) and !plan.generated and
                plan.style.border_width == null and (plan.style.opacity orelse 1) == 1 and
                plan.style.text_decoration_line != .underline,
            .flex_item = plan.flex_item,
            .precise_ordinary_row = plan.primary_flex_row,
            .precise_ordinary_text = if (plan.flow_parent) |parent|
                fixed_stock_interaction and metrics != null and text.len != 0 and !plan.block and !plan.flex_item and
                    !plan.generated and plan.navigation_href == null and !hasTranslation(plan.style) and
                    plans[parent].flex_item and plans[parent].id <= doc.nodes.len and plan.id <= doc.nodes.len and
                    dom.eq(doc.nodes[plans[parent].id - 1].value, "main") and
                    isAny(doc.nodes[plan.id - 1].value, &.{ "h1", "h2", "h3", "h4", "h5", "h6" }) and
                    plan.style.width == null and plan.style.height == null and plan.style.outline_style == null
            else
                false,
            .proven_nav_row = plan.proven_nav_row,
            .capped_nested_row = plan.capped_nested_row,
            .fixed_nested_row = plan.fixed_nested_row,
            .border_only_flex_rule = plan.passive_flex_rule,
            .marker_free_nav_item = plan.flex_item and plan.admitted_flex_owner != null and
                plan.style.list_style == .none and plan.id <= doc.nodes.len and dom.eq(doc.nodes[plan.id - 1].value, "li"),
            .fractional_track_body = fixed_stock_interaction and plan.flex_item and plan.style.height == null and
                (for (plans[plan_index + 1 .. count]) |child| {
                    if (child.flow_parent == plan_index) break true;
                } else false),
            .fractional_track_leaf = fractional_track_leaf,
            .nested_max_row = plan.max_content_toolbar or plan.fixed_intrinsic_flex,
            .fixed_intrinsic_flex = plan.fixed_intrinsic_flex,
            .owned_intrinsic_row = plan.owned_intrinsic_row,
            .owned_relative_title = plan.owned_relative_title,
            .replaced_line = if (plan.inline_svg_line) |line| .{ .width_64 = line.width64(), .height_64 = line.line_height_64 } else null,
            .precise_inline_replaced = if (plan.inline_svg_line) |line| line.image_width_64 != null else false,
            .flex_precise_text = plan.anonymous_flex_text or (plan.flex_item and text.len > 0 and
                metrics != null and (metrics.?.face.tight_cell_ink or metrics.?.face.ordinary_cell_ink) and
                !plan.generated and plan.navigation_href == null and plan.admitted_flex_owner != null and
                (plans[plan.admitted_flex_owner.?].primary_flex_row or plans[plan.admitted_flex_owner.?].max_content_toolbar or
                    plans[plan.admitted_flex_owner.?].fixed_intrinsic_flex or plans[plan.admitted_flex_owner.?].owned_intrinsic_inner)) or (plan.flex_item and text.len > 0 and
                metrics != null and (metrics.?.face.tight_cell_ink or metrics.?.face.ordinary_cell_ink) and
                !plan.generated and plan.navigation_href == null and plan.admitted_flex_owner != null and
                plans[plan.admitted_flex_owner.?].flex_item and plans[plan.admitted_flex_owner.?].flex_row != null and
                plans[plan.admitted_flex_owner.?].flex_row.?.direction == .row and
                plans[plan.admitted_flex_owner.?].flex_row.?.justify == .space_between and
                plans[plan.admitted_flex_owner.?].admitted_flex_owner != null and
                plans[plans[plan.admitted_flex_owner.?].admitted_flex_owner.?].fit_auto_scroll),
            .flex_overflow = if ((if (responsive_table) |t| t.plan == plan_index else false) or plan.overflow_hidden_bfc or (has_scope_sticky and !plan.flex_item and plan.style.overflow_x == .clip and plan.style.overflow_y == .clip))
                .visible
            else if ((plan.style.overflow_x orelse cascade.Overflow.visible).scrollable() or
                (plan.style.overflow_y orelse cascade.Overflow.visible).scrollable())
                .scrollable
            else if ((plan.style.overflow_x orelse .visible) != .visible or (plan.style.overflow_y orelse .visible) != .visible)
                .clip
            else
                .visible,
            .flex_sizing = if (plan.flex_item and plan.grid_item == null) try mapFlexItem(plan.style) else null,
            .disabled = plan.disabled,
            .content_width = if (plan.style.width) |w| switch (w) {
                .px => |n| n,
                else => null,
            } else null,
            .relative_width = if (!fractional_track_leaf and plan.style.width != null) switch (plan.style.width.?) {
                .percent => |n| n,
                else => null,
            } else null,
            .fractional_width = if (fractional_track_leaf and plan.style.width.? == .percent)
                .{ .significand = @as(u64, plan.style.width.?.percent) * 10, .scale = 1, .unit = .percent }
            else
                fractionalWidth(plan.style.width),
            .intrinsic_width = intrinsic,
            .min_width = try widthBound(plan.style.min_width),
            .max_width = try widthBound(plan.style.max_width),
            .content_height = fixedHeight(plan.style.height),
            .relative_height = percentHeight(plan.style.height),
            .aspect_ratio = preferredAspectRatio(plan.style),
            .min_height = heightBound(plan.style.min_height),
            .max_height = heightBound(plan.style.max_height),
            .stretch = stretchFor(plan.style),
            .padding = paddingFor(plan.style, options.padding),
            .percent_padding = percentagePaddingFor(plan.style),
            .margin = .{
                .top = if (plan.flow_parent != null or (plan.style.position orelse cascade.Position.static).outOfFlow()) nonPercentMargin(plan.style.margin_top) else try resolveMargin(plan.style.margin_top, 0, containing_width),
                .right = if (plan.flow_parent != null or (plan.style.position orelse cascade.Position.static).outOfFlow()) nonPercentMargin(plan.style.margin_right) else try resolveMargin(plan.style.margin_right, 0, containing_width),
                .bottom = if (plan.flow_parent != null or (plan.style.position orelse cascade.Position.static).outOfFlow()) nonPercentMargin(plan.style.margin_bottom) else try resolveMargin(plan.style.margin_bottom, 0, containing_width),
                .left = if (plan.flow_parent != null or (plan.style.position orelse cascade.Position.static).outOfFlow()) nonPercentMargin(plan.style.margin_left) else try resolveMargin(plan.style.margin_left, 0, containing_width),
            },
            .percent_margin = if (plan.flow_parent != null) .{
                .top = marginPercent(plan.style.margin_top),
                .right = marginPercent(plan.style.margin_right),
                .bottom = marginPercent(plan.style.margin_bottom),
                .left = marginPercent(plan.style.margin_left),
            } else .{},
            .auto_margin = .{ .left = marginIsAuto(plan.style.margin_left), .right = marginIsAuto(plan.style.margin_right) },
            .flex_auto_block = if (plan.flex_item and
                (marginIsAuto(plan.style.margin_top) or marginIsAuto(plan.style.margin_bottom)))
                .{ .top = marginIsAuto(plan.style.margin_top), .bottom = marginIsAuto(plan.style.margin_bottom) }
            else
                null,
            .box_sizing = if (plan.style.box_sizing == .border_box) .border_box else .content_box,
            .border_width = plan.style.border_width orelse 0,
            .border_edges = if (plan.border_edges) |edges| edges.widths() else null,
            .white_space = plan.white_space,
            .rtl_containing = containing_rtl[plan_index],
            .forced_break = span.forced_break,
            .overflow_wrap = switch (plan.style.overflow_wrap orelse .normal) {
                .normal => .normal,
                .anywhere => .anywhere,
                .break_word => .break_word,
            },
        };
    }
    if (control_group) |group| {
        const nested = if (plans[group.owner].admitted_flex_owner) |parent| plans[parent].max_content_toolbar else false;
        if (nested) {
            blocks[group.owner].measured_compound_row = .{ .width_64 = group.measured.width_64, .height_64 = group.measured.height_64 };
        } else {
            blocks[group.owner].replaced_line = .{ .width_64 = group.measured.width_64, .height_64 = group.measured.height_64 };
        }
    }
    if (icon_control) |staged| {
        blocks[staged.owner].measured_compound_row = .{ .width_64 = staged.width_64, .height_64 = staged.height_64 };
    }
    const placements = try allocator.create([layout.max_blocks]positioned.Placement);
    defer allocator.destroy(placements);
    var any_positioned = false;
    for (plans[0..count], placements[0..count]) |plan, *placement| {
        placement.* = positioned.Placement.fromStyle(plan.style, plan.positioned_parent);
        if (plan.owned_relative_title) placement.position = .static;
        placement.static_position_parent = plan.static_position_parent;
        placement.inline_static_block_start = plan.inline_static_block_start;
        any_positioned = any_positioned or placement.position != .static;
    }
    var owned_static_stack: [layout.max_blocks]?i64 = @splat(null);
    try buildOwnedFlexStack(plans[0..count], placements[0..count], doc, &owned_static_stack);
    try validateZeroOffsetGridPaint(plans[0..count], placements[0..count], doc);
    const any_sticky = for (placements[0..count]) |p| {
        if (p.position == .sticky) break true;
    } else false;
    const any_fixed = for (placements[0..count]) |p| {
        if (p.position == .fixed) break true;
    } else false;
    if (any_fixed and !root_viewport_overflow_visible) return error.UnsupportedFixedScope;
    if (prefs.plain_root_wheel or prefs.plain_root_programmatic) {
        if (!standards_body or receipt == null or prefs.initial_pointer_outside or !root_viewport_overflow_visible or
            !(body_flow orelse return error.UnsupportedScrollFixture).viewport_overflow_visible)
            return error.UnsupportedScrollFixture;
        if (prefs.plain_root_programmatic and
            (loader == null or attrs != null or prefs.plain_root_wheel or prefs.initial_focus != .unproved or
                prefs.reference_runtime != .chromium_158_linux_headless_stock or prefs.scroll_behavior != .static_fixed_offset or
                prefs.navigation_links or prefs.authored_container_generation != null))
            return error.UnsupportedScrollFixture;
        for (plans[0..count], placements[0..count], blocks[0..count]) |plan, placement, block| {
            const scoped_viewport_fixed = if (prefs.plain_root_programmatic and placement.position == .fixed) witness: {
                // Existing collector already requires a direct-body fixed
                // host and rejects transforms. This is one plain, non-text
                // and non-interactive opaque solid rectangular leaf only.
                const style = plan.style;
                if (plan.id == 0 or plan.id > doc.nodes.len) break :witness false;
                var containing = doc.nodes[plan.id - 1].parent;
                while (containing) |parent| : (containing = doc.nodes[parent].parent) {
                    const ancestor = states[parent].computed.style;
                    const caps = ancestor.contain orelse cascade.Containment{};
                    if (hasTranslation(ancestor) or (ancestor.filter != null and ancestor.filter.? != .none) or
                        ancestor.backdrop_filter != null or caps.layout or caps.paint or sizeContainer(ancestor))
                        break :witness false;
                }
                if (placement.parent != null or block.text.len != 0 or block.content_width == null or
                    block.content_height == null or plan.navigation_href != null or plan.svg_picture != null or
                    plan.inline_svg_line != null or hiddenVisibility(style) or (style.opacity orelse 1) != 1 or
                    hasPhysicalBorder(style) or style.hasCornerPaint() or style.box_shadow != null or
                    style.outline_style != null or style.clip != null or style.clip_path != null or
                    style.filter != null or style.backdrop_filter != null or hasBackgroundImage(style) or
                    (style.background_color orelse break :witness false).a != 255 or
                    !std.meta.eql(block.margin, layout.Margins{}) or
                    !std.meta.eql(block.padding orelse layout.Insets{}, layout.Insets{}))
                    break :witness false;
                break :witness true;
            } else false;
            if (placement.sticky_port != .visible or
                (placement.position != .static and placement.position != .sticky and !scoped_viewport_fixed) or
                block.flow_parent != null or block.flex_row != null or block.flex_item or block.grid_template != null or
                block.kind != .text or plan.generated or plan.columns != null or hasTranslation(plan.style))
                return error.UnsupportedScrollFixture;
        }
    }
    // A descendant may keep its own ordinary nested flow, but a detached
    // flex item's containing context must not carry positional, clip or
    // independent stacking behavior through this narrow measurement lane.
    var inside_measured_flex: [layout.max_blocks]bool = @splat(false);
    var inside_auto_scroll_fit: [layout.max_blocks]bool = @splat(false);
    var require_single_run_ink: [layout.max_blocks]bool = @splat(false);
    for (blocks[0..count], plans[0..count], placements[0..count], 0..) |block, plan, placement, i| {
        const parent = block.flow_parent orelse block.admitted_flex_owner orelse continue;
        inside_measured_flex[i] = blocks[parent].flex_item or inside_measured_flex[parent];
        inside_auto_scroll_fit[i] = blocks[parent].fit_auto_scroll or inside_auto_scroll_fit[parent];
        if (!inside_measured_flex[i]) continue;
        const cell_fit = if (block.font) |font|
            (font.face.tight_cell_ink or font.face.ordinary_cell_ink) and font.canFitInkInLine()
        else
            false;
        const run_fit = if (block.font) |font|
            plan.anonymous_flex_text and block.inline_advances_64.len == 0 and block.inline_metric_runs.len == 0 and
                font.canFitWholeRunInkInLine()
        else
            false;
        require_single_run_ink[i] = inside_auto_scroll_fit[i] and block.text.len != 0 and !cell_fit and run_fit;
        if (placement.position != .static or
            (placement.sticky_port != .visible and !block.fit_auto_scroll and !(if (responsive_table) |t| t.plan == i else false)) or
            (placement.level != null and !plan.owned_flex_stack) or
            plan.generated or plan.navigation_href != null or ((plan.style.opacity orelse 1) != 1 and !plan.passive_flex_rule) or
            hasTranslation(plan.style) or plan.style.hasCornerPaint() or plan.style.box_shadow != null or
            (inside_auto_scroll_fit[i] and (plan.style.outline_style != null or
                (block.text.len != 0 and (!block.flex_precise_text or (!cell_fit and !run_fit))))) or
            hiddenVisibility(plan.style))
            return error.UnsupportedFlexItem;
    }
    var sticky_flex_owners: [layout.max_blocks]?usize = @splat(null);
    var sticky_inset_band: [layout.max_blocks]bool = @splat(false);
    if (any_sticky) {
        if (!root_viewport_overflow_visible) return error.UnsupportedStickyScrollport;
        var row_owner: ?usize = null;
        for (plans[0..count], blocks[0..count], placements[0..count], 0..) |plan, block, placement, i| {
            if ((placement.sticky_port == .unproved and !block.fit_auto_scroll and !(if (responsive_table) |t| t.plan == i else false)) or hasTranslation(plan.style) or
                (placement.sticky_port != .visible and plan.style.hasCornerPaint()) or
                block.grid_template != null or block.grid_item != null or
                (placement.position != .static and placement.position != .sticky and placement.position != .fixed))
                return error.UnsupportedStickyScope;
            if (block.flow_parent) |parent| {
                if (placements[parent].position == .sticky or placements[parent].position == .fixed) return error.UnsupportedStickyScope;
            }
            if (block.flex_item) {
                const parent = block.admitted_flex_owner orelse row_owner orelse return error.UnsupportedStickyFlexScope;
                const node = doc.nodes[plan.id - 1];
                if (node.parent == null or plans[parent].id != node.parent.? + 1) return error.UnsupportedStickyFlexScope;
                if (placements[parent].position == .sticky) {
                    sticky_inset_band[i] = inset_band: {
                        const shadow = plan.style.box_shadow orelse break :inset_band false;
                        if (shadow != .inset or !fixed_stock_interaction or plan.block or plan.generated or
                            plan.style.background_color == null or plan.style.background_color.?.a == 0 or
                            (plan.style.opacity orelse 1) != 1 or
                            hasPhysicalBorder(plan.style) or plan.style.hasCornerPaint() or hasTranslation(plan.style) or
                            hasBackgroundImage(plan.style) or (plan.style.background_clip orelse .border_box) != .border_box or
                            shadow.inset.y != 0 or shadow.inset.x == 0 or shadow.inset.spread != 0 or @abs(shadow.inset.x) > 8)
                            break :inset_band false;
                        break :inset_band true;
                    };
                    if (placement.position != .static or placement.sticky_port != .visible or block.flow_parent != null or
                        block.flex_row != null or block.kind != .text or plan.generated or block.floating != null or
                        (block.flex_sizing orelse layout.FlexSizing{}).order != 0 or
                        (plan.style.box_shadow != null and plan.style.box_shadow.? != .none and !sticky_inset_band[i]))
                        return error.UnsupportedStickyFlexScope;
                    sticky_flex_owners[i] = parent;
                }
            } else {
                row_owner = if (block.flex_row != null) i else null;
                if (block.flex_row) |row| if (placement.position == .sticky) {
                    if (block.flow_parent != null or block.text.len != 0 or row.wrap or row.direction != .row or
                        placement.sticky_port != .visible or plan.generated or !std.meta.eql(block.margin, layout.Margins{}) or
                        !std.meta.eql(block.auto_margin, layout.AutoMargins{}) or
                        ((placement.level orelse 0) < 0 and root_background != null and
                            (if (body_background) |c| c.a != 0 else false)))
                        return error.UnsupportedStickyFlexScope;
                };
            }
        }
    } else for (placements[0..count], plans[0..count]) |p, plan| {
        if (p.sticky_port == .clip and !plan.flex_item) return error.UnsupportedFlexOverflow;
    }
    for (plans[0..count], blocks[0..count], placements[0..count], sticky_inset_band[0..count]) |plan, box, placement, inset_band| if (plan.style.box_shadow) |shadow| {
        const certified_shadow = standards_body and receipt != null and
            prefs.scroll_behavior == .static_fixed_offset and prefs.reference_runtime == .chromium_158_linux_headless_stock and
            !plan.generated and !hasTranslation(plan.style) and (plan.style.opacity orelse 1) == 1;
        switch (shadow) {
            .none => {},
            .inset => if (!certified_shadow or !prefs.initial_pointer_outside or (any_positioned and !inset_band)) return error.UnsupportedInsetShadowScope,
            // Extra linked syntax remains typed in cascade, but only
            // black zero-spread geometry has an exact raster implementation.
            .exterior => |exterior| if (!exterior.exactRasterSubset() or !certified_shadow or !root_viewport_overflow_visible or plan.flow_parent != null or
                (!prefs.initial_pointer_outside and !(placement.position == .sticky and box.flex_row != null)))
                return error.UnsupportedExteriorShadowScope,
        }
    };
    if (any_sticky and trusted) {
        var item_counts: [layout.max_blocks]u16 = @splat(0);
        for (sticky_flex_owners[0..count]) |maybe| if (maybe) |owner| {
            item_counts[owner] += 1;
        };
        for (blocks[0..count], plans[0..count], sticky_flex_owners[0..count]) |*block, plan, maybe| {
            const owner = maybe orelse continue;
            const row = blocks[owner].flex_row orelse continue;
            const sizing = block.flex_sizing orelse layout.FlexSizing{};
            if (item_counts[owner] == 1 and block.fractional_width != null and block.text.len != 0 and
                block.kind == .text and block.font != null and block.flex_overflow == .visible and
                (block.font.?.face.tight_cell_ink or block.font.?.face.ordinary_cell_ink or
                    (block.white_space == .nowrap and block.inline_metric_runs.len == 0 and
                        (block.font.?.face.face_id == 1 or block.font.?.face.face_id == 2))) and
                block.font.?.advanceY() >= block.font.?.face.ascent_64 + block.font.?.face.descent_64 and
                row.direction == .row and !row.wrap and (row.justify == .start or row.justify == .space_between) and
                row.alignment != .baseline and sizing.basis == .auto and sizing.grow == 0 and sizing.shrink == 0 and
                sizing.order == 0 and !plan.generated and plan.navigation_href == null)
                block.flex_precise_text = true;
        }
    }
    const fractional_document = for (blocks[0..count]) |block| {
        if (block.fractional_width != null) break true;
    } else false;
    if (fractional_document) {
        if (!standards_body or receipt == null or (!prefs.initial_pointer_outside and !any_sticky) or
            prefs.scroll_behavior != .static_fixed_offset or prefs.reference_runtime != .chromium_158_linux_headless_stock)
            return error.UnsupportedFractionalWidthScope;
        for (plans[0..count], blocks[0..count], 0..) |plan, block, i| {
            if (hasTranslation(plan.style) or (any_positioned and block.fractional_width != null and sticky_flex_owners[i] == null and !block.fractional_track_leaf))
                return error.UnsupportedFractionalWidthScope;
        }
    }
    if (any_positioned) for (plans[0..count]) |plan| {
        if (plan.generated or plan.columns != null or (plan.flow_root and !(any_sticky and
            plan.style.overflow_x == .hidden and plan.style.overflow_y == .hidden)) or (plan.style.float orelse .none) != .none or
            (plan.style.clear orelse .none) != .none or ((plan.style.opacity orelse 1) != 1 and !plan.passive_flex_rule))
            return error.UnsupportedPositionScope;
        if (plan.flex_item and plan.style.z_index != null)
            return error.UnsupportedPositionScope;
    };
    for (plans[0..count], blocks[0..count]) |plan, block| {
        if (block.percent_padding.any() and (!standards_body or any_positioned or plan.generated or
            block.kind != .text or plan.flex_item or plan.flex_row != null or plan.grid_template != null or
            plan.columns != null or hasTranslation(plan.style) or block.floating != null or
            block.clear_float != .none or block.flow_root or block.flex_overflow != .visible))
            return error.UnsupportedPercentagePaddingScope;
    }
    const nested_margin_scope = if (standards_body and !any_positioned) eligible: {
        for (plans[0..count], blocks[0..count]) |plan, block| {
            if (plan.generated or block.kind != .text or plan.flex_item or plan.flex_row != null or
                plan.grid_template != null or plan.columns != null or hasTranslation(plan.style) or
                (plan.style.opacity orelse 1) != 1 or block.floating != null or block.clear_float != .none or block.flex_overflow != .visible)
                break :eligible false;
        }
        break :eligible true;
    } else false;
    if (nested_margin_scope) for (blocks[0..count]) |*block| {
        block.allow_nested_leading_margin = block.aspect_ratio == null;
    };
    // An earlier empty sibling can paint below the last sibling's flow
    // end. In this confined no-clip, no-stacking case source order remains
    // sufficient, but the painted reach must not change the flow cursor.
    const empty_overlap_scope = if (nested_margin_scope) eligible: {
        for (blocks[0..count]) |block| {
            if (block.flow_root or (block.flow_parent == null and (block.margin.top < 0 or block.margin.bottom < 0)))
                break :eligible false;
        }
        break :eligible true;
    } else false;
    if (empty_overlap_scope) for (blocks[0..count], plans[0..count]) |*block, plan| {
        block.allow_empty_sibling_overlap = block.text.len == 0 and block.aspect_ratio == null and
            ordinaryClearanceMarginLeaf(plan) and
            (plan.style.overflow_x orelse .visible) == .visible and (plan.style.overflow_y orelse .visible) == .visible and
            (if (plan.style.background_color) |paint| paint.a == 0 or paint.a == 255 else true);
    };
    // A cleared ordinary container may measure its first child's
    // adjoining top strut before the sibling-float floor is known. Limit
    // this projection to one ordinary, normally positioned fixed-height
    // leaf so clearance cannot invalidate internal float or line layout.
    if (standards_body and trusted and !any_positioned) {
        var children: [layout.max_blocks]u8 = @splat(0);
        for (blocks[0..count]) |block| if (block.flow_parent) |parent| {
            children[parent] +|= 1;
        };
        for (blocks[0..count], 0..) |*child, i| {
            const parent = child.flow_parent orelse continue;
            const clearer = &blocks[parent];
            if (child.margin.top == 0 or !nested_owner[parent] or nested_owner[i] or
                child.kind != .text or child.text.len != 0 or child.content_height == null or child.content_height.? == 0 or
                child.floating != null or child.flow_root or child.clear_float != .none or child.aspect_ratio != null or
                clearer.clear_float == .none or clearer.kind != .text or clearer.text.len != 0 or
                clearer.floating != null or clearer.flow_root or clearer.aspect_ratio != null or
                !ordinaryClearanceMarginLeaf(plans[i]) or !ordinaryClearanceMarginLeaf(plans[parent])) continue;
            if (children[parent] != 1) continue;
            child.allow_nested_leading_margin = true;
            clearer.allow_nested_leading_margin = true;
        }
    }
    // The existing source-order painter is enough for empty opaque boxes
    // in ordinary block flow, but not a substitute for a general
    // overflow/stacking/selection implementation.
    const simple_overflow_scope = if (standards_body and !any_positioned) eligible: {
        for (plans[0..count], blocks[0..count]) |plan, block| {
            if (plan.generated or block.kind != .text or plan.flex_item or plan.flex_row != null or
                plan.grid_template != null or plan.columns != null or hasTranslation(plan.style) or
                block.floating != null or block.clear_float != .none or block.flow_root or
                (if (plan.style.background_color) |paint| paint.a != 0 and paint.a != 255 else false) or
                (plan.style.opacity orelse 1) != 1 or block.margin.top < 0 or block.margin.bottom < 0)
                break :eligible false;
        }
        break :eligible true;
    } else false;
    if (simple_overflow_scope) for (blocks[0..count], 0..) |*block, i| {
        block.allow_visible_child_overflow = (block.content_height != null or block.max_height != null) and block.text.len == 0 and
            block.aspect_ratio == null and block.flex_overflow == .visible;
        block.allow_visible_text_overflow = i + 1 == count and block.kind == .text and block.text.len != 0 and
            block.aspect_ratio == null and block.flex_overflow == .visible and !plans[i].style.hasCornerPaint() and
            block.font != null;
    };
    if (responsive_table) |*table| {
        const flow = body_flow orelse return error.UnsupportedResponsiveTableScope;
        const probe = try proof_storage.allocator().create(Frame);
        probe.* = .{};
        _ = try flow.applyPositioned(blocks[0..count], placements[0..count], sticky_flex_owners[0..count], options, geometry[0..count], &probe.lines, &probe.body_geometry, &probe.body_geometry_precision, prefs.plain_root_programmatic);
        table.width_64 = ResponsiveTable.usedWidth(geometry[table.plan]);
        const exact = try table.compose(allocator, proof_storage.allocator(), doc, indexes, sheet, implied_shell, variable_storage.allocator(), options, prefs.text_metrics.?, loaded_ahem, attrs != null, prefs.html_character_reference, .{ .width_64 = table.width_64 });
        if (exact.result.document_height == 0 or exact.result.document_height_64 != null)
            return error.UnsupportedResponsiveTableScope;
        table.height = exact.result.document_height;
        blocks[table.plan].content_height = table.height;
    }
    const fixed_group = if (fixed_subtree_node) |source_id| bounded: {
        if (container_stage != null or responsive_table != null or nested_table != null or fixed_row_count != 0 or
            control_group != null or icon_control != null or inline_atom_count != 0)
            return error.UnsupportedFixedScope;
        const fixed_subtree = @import("fixed_subtree.zig");
        const parents = try proof_storage.allocator().alloc(?usize, doc.nodes.len);
        for (doc.nodes, parents) |entry, *parent| parent.* = if (entry.parent) |j| j else null;
        var plan_sources: [layout.max_blocks]usize = undefined;
        for (plans[0..count], plan_sources[0..count], 0..) |plan, *id, j| {
            if (plan.id == 0 or plan.id > doc.nodes.len or plan.generated or plan.anonymous_body or
                plan.auto_visibility or hasTranslation(plan.style) or (plan.style.opacity orelse 1) != 1)
                return error.UnsupportedFixedScope;
            id.* = plan.id - 1;
            if (id.* != source_id and placements[j].position != .static) return error.UnsupportedFixedScope;
        }
        const region = try fixed_subtree.sourcePartition(parents, plan_sources[0..count], source_id);
        for (plans[region.first..region.end]) |plan| {
            if (!fixedSubtreeStyle(plan.style) or plan.block or plan.navigation_href != null or
                (!plan.fixed_block_svg and (plan.svg_picture != null or plan.inline_svg_child != null)) or
                (plan.fixed_block_svg and (plan.svg_picture == null or plan.inline_svg_line == null or
                    plan.inline_svg_child == null or !plan.flex_item)) or
                plan.orthogonal_overlay != null or plan.paint_containment or plan.columns != null)
                return error.UnsupportedFixedScope;
        }
        break :bounded @as(?struct { first: usize, end: usize }, .{ .first = region.first, .end = region.end });
    } else null;
    next.result = if (fixed_group) |group| joined: {
        const flow = body_flow orelse return error.UnsupportedFixedScope;
        const fixed_subtree = @import("fixed_subtree.zig");
        const scratch = proof_storage.allocator();
        const fixed_count = group.end - group.first;
        const normal_count = count - fixed_count;
        const normal_blocks = try scratch.alloc(layout.Block, normal_count);
        const normal_positions = try scratch.alloc(positioned.Placement, normal_count);
        const group_blocks = try scratch.alloc(layout.Block, fixed_count);
        const group_positions = try scratch.alloc(positioned.Placement, fixed_count);
        _ = try fixed_subtree.detach(scratch, blocks[0..count], placements[0..count], group.first, group.end, normal_blocks, normal_positions, group_blocks, group_positions);
        const normal_geometry = try scratch.alloc(layout.Box, normal_count);
        var laid = try flow.apply(normal_blocks, options, normal_geometry, &next.lines, &next.body_geometry, &next.body_geometry_precision);
        @memcpy(geometry[0..group.first], normal_geometry[0..group.first]);
        @memcpy(geometry[group.end..count], normal_geometry[group.first..]);
        const line_tail = next.lines[laid.lines_written..];
        const staged = try fixed_subtree.stage(scratch, group_blocks, group_positions, .{
            .viewport_containing_block = true,
            // Within the group all descendants are static. Interactions
            // between actual isolation contexts are still certified below,
            // before publication of the composed frame.
            .atomic_original_paint_group = true,
        }, options, geometry[group.first..group.end], line_tail[0..@min(2048, line_tail.len)]);
        for (geometry[group.first..group.end]) |*box| box.first_line += laid.lines_written;
        laid.lines_written += staged.lines_written;
        laid.boxes_written += staged.boxes_written;
        break :joined laid;
    } else if (container_stage) |*sizing| measured: {
        if (any_positioned) return error.UnprovenContainerFrame;
        for (blocks[0..count]) |block| {
            if (block.floating != null or block.clear_float != .none or block.flex_row != null or block.flex_item or
                block.columns != null or block.grid_template != null or block.grid_item != null)
                return error.UnprovenContainerFrame;
        }
        const flow = body_flow orelse return error.UnprovenContainerFrame;
        var actual: [layout.max_blocks]layout.InlineMeasurement = undefined;
        const laid = try flow.applyMeasured(blocks[0..count], options, geometry[0..count], &next.lines, &next.body_geometry, &next.body_geometry_precision, sizing.generation, actual[0..count]);
        const confirmed = try sizing.confirm(actual[0..count]);
        // Empty formatting contexts can interact with the outer collapsing
        // sibling strut; do not certify that boundary in this profile.
        var has_size = false;
        for (sizing.entries()) |host| {
            const box = geometry[host.width.flow_index];
            if (box.rect.height == 0) return error.UnprovenContainerFrame;
            if (host.block) |block| {
                has_size = true;
                const completed = blocks[host.width.flow_index];
                if (!std.meta.eql(try measureDefiniteContainerBlock(completed), block) or
                    box.id != host.width.owner_id or box.rect.height != block.border_box_px or
                    (box.precise != null and box.precise.?.height_64 != block.border_box_px * layout.subpixels_per_px))
                    return error.UnprovenContainerFrame;
            }
        }
        if (candidate.?.original_guard_candidates == 0 and !has_size and sizing.margin_width_uses == 0)
            return error.UnprovenContainerFrame;
        receipt.?.container_frame = confirmed;
        next.certification = receipt.?.*;
        break :measured laid;
    } else if (body_flow) |flow|
        try flow.applyPositioned(blocks[0..count], placements[0..count], sticky_flex_owners[0..count], options, geometry[0..count], &next.lines, &next.body_geometry, &next.body_geometry_precision, prefs.plain_root_programmatic)
    else
        try layout.layout(blocks[0..count], options, geometry[0..count], &next.lines);
    // The current square color emitter needs an integral horizontal
    // edge; precise transparent text can still use the native px64 track.
    for (plans[0..count], geometry[0..count]) |plan, box| {
        if ((plan.solitary_inline_grid or plan.grid_item_at_start) and plan.style.background_color != null and
            box.horizontal != null and box.horizontal.?.width_px64 % layout.subpixels_per_px != 0)
            return error.UnsupportedInlineGridScope;
    }
    // Relevance is measured on actual used box geometry, in source
    // order. A far auto-height host reserves its specified intrinsic
    // fallback and forces reflow before considering later hosts. Never
    // classify from stale geometry or a caller-supplied location.
    var skipped_auto: [layout.max_blocks]bool = @splat(false);
    var visibility_measured: usize = 0;
    for (plans[0..count], 0..) |host, i| {
        if (!host.auto_visibility) continue;
        if (visibility_measured == 16 or any_positioned or responsive_table != null or
            nested_table != null or container_stage != null or fixed_row_count != 0)
            return error.UnsupportedContentVisibilityScope;
        visibility_measured += 1;
        const used = geometry[i];
        if (used.horizontal != null or used.precise != null or used.rect.x >= options.width or used.rect.width == 0)
            return error.UnsupportedContentVisibilityProximity;
        const cutoff_twice: u64 = @as(u64, options.height) * 5;
        const y_twice: u64 = @as(u64, used.rect.y) * 2;
        // The exact margin edge needs IntersectionObserver's empty
        // overflow-clip-edge and threshold behavior, outside this lane.
        if (y_twice == cutoff_twice) return error.UnsupportedContentVisibilityProximity;
        if (y_twice < cutoff_twice) continue;
        skipped_auto[i] = true;
        if (blocks[i].content_height != null) continue;
        blocks[i].content_height = host.intrinsic_height;
        const flow = body_flow orelse return error.UnsupportedContentVisibilityScope;
        const before = used.rect.y;
        next.result = try flow.applyPositioned(blocks[0..count], placements[0..count], sticky_flex_owners[0..count], options, geometry[0..count], &next.lines, &next.body_geometry, &next.body_geometry_precision, prefs.plain_root_programmatic);
        if (geometry[i].rect.y != before or geometry[i].precise != null or geometry[i].rect.height != host.intrinsic_height)
            return error.UnsupportedContentVisibilityProximity;
    }
    // Translate used border-box geometry after normal flow and positioned
    // insets; siblings remain laid out at their original in-flow positions.
    for (plans[0..count], geometry[0..count], 0..) |plan, *box, i| {
        if (!hasTranslation(plan.style)) continue;
        if (plan.navigation_href != null or blocks[i].kind != .text) return error.UnsupportedTranslationScope;
        const t = try cascade.Translate.Value.plus(plan.style.transform orelse .{}, plan.style.translate orelse .{});
        const unit = layout.subpixels_per_px;
        const raw = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
        if (t.reflected()) {
            // Only an opaque rectangular leaf is invariant under reflection.
            const block = blocks[i];
            const color = plan.style.background_color orelse return error.UnsupportedTranslationScope;
            if (color.a != 255 or block.text.len != 0 or plan.svg_picture != null or plan.grid_template != null or
                plan.flex_row != null or plan.columns != null or nested_owner[i] or plan.style.clip_path != null or
                plan.style.clip != null or hasPhysicalBorder(plan.style) or plan.style.hasCornerPaint() or
                !std.meta.eql(paddingFor(plan.style, options.padding) orelse layout.Insets{}, layout.Insets{}) or
                hasBackgroundImage(plan.style) or plan.style.outline_style != null or plan.style.box_shadow != null or
                box.horizontal != null or box.continuations != null or plan.paint_containment or plan.auto_visibility)
                return error.UnsupportedTranslationScope;
        }
        const shift = t.boundaryShift(plan.style.transform_origin, @floatFromInt(box.rect.width), @as(f64, @floatFromInt(raw.height_64)) / unit) catch return error.UnsupportedTranslationPrecision;
        try positioned.shift(box, &next.lines, shift[0], shift[1], options);
        const final = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
        const end = final.y_64 + final.height_64;
        const extent = next.result.document_height_64 orelse next.result.document_height * unit;
        if (end > extent) {
            next.result.document_height = layout.ceilPx(end);
            next.result.document_height_64 = if (end % unit != 0) end else null;
        }
    }
    for (plans[0..count], 0..) |host_plan, host_index| {
        if (!host_plan.paint_containment) continue;
        // A paint containment box is an isolated stacking context. The
        // existing flat painter is equivalent only when no outside box
        // intersects it in this narrow, otherwise ordinary flow lane.
        for (plans[0..count], 0..) |outside, i| {
            if (i == host_index) continue;
            var parent = outside.flow_parent;
            while (parent != null and parent.? != host_index) parent = plans[parent.?].flow_parent;
            if (parent != null) continue;
            if (outside.generated or outside.svg_picture != null or outside.style.box_shadow != null or
                outside.style.outline_style != null or hasTranslation(outside.style))
                return error.UnsupportedContainmentScope;
            if (clippedContainedRect(geometry[host_index].visible, geometry[i].visible) != null)
                return error.UnsupportedContainmentScope;
        }
    }
    // In this lane simple descendant solid paint is a rectangle, so
    // intersect its visible carrier with the containing padding box.
    // The rectangle in normal layout remains unchanged.
    for (plans[0..count], 0..) |plan, i| {
        if (plan.paint_containment and (blocks[i].text.len != 0 or plan.generated or geometry[i].actionable))
            return error.UnsupportedContainmentScope;
        var at = plan.flow_parent;
        while (at) |ancestor| : (at = plans[ancestor].flow_parent) {
            const host_plan = plans[ancestor];
            if (!host_plan.paint_containment) continue;
            const box = &geometry[i];
            const host = geometry[ancestor];
            if (plan.generated or plan.block or plan.svg_picture != null or plan.inline_svg_line != null or
                blocks[i].text.len != 0 or box.actionable or box.continuations != null or box.horizontal != null or
                box.precise != null or host.horizontal != null or host.precise != null or
                box.visible_precise != null or host.visible_precise != null or
                (plan.style.opacity orelse 1) != 1 or (plan.style.float orelse .none) != .none or
                (plan.style.clear orelse .none) != .none or hasTranslation(plan.style) or
                hasPhysicalBorder(plan.style) or plan.style.hasCornerPaint() or
                plan.style.outline_style != null or plan.style.box_shadow != null or hasBackgroundImage(plan.style) or
                (plan.style.background_color != null and plan.style.background_color.?.a != 255))
                return error.UnsupportedContainmentScope;
            box.visible = if (skipped_auto[ancestor]) null else clippedContainedRect(box.visible, host.visible);
        }
    }
    if (body_background) |color| if (color.a != 0) {
        // With a transparent root, the first body background is used as
        // canvas background instead of being painted again on the body.
        // An opaque root is the canvas and leaves the body paint local.
        if (root_background == null) {
            if (color.a != 255 and color.a != 0) return error.UnsupportedAlphaColor;
            next.canvas_color = color;
        } else if (next.body_geometry) |body_rect| {
            if (layout.clipVertical(body_rect, next.body_geometry_precision, options.height, options.scroll_y)) |clip|
                next.body_paint = .{ .rect = clip.rect, .color = color, .precise = clip.precise };
        }
    };
    if (next.backdrop) |filter| {
        if (count != 1 or plans[0].id != filter.owner or plans[0].block or plans[0].generated or
            plans[0].flow_parent != null or geometry[0].continuations != null or geometry[0].actionable)
            return error.UnsupportedBackdropFilterStructure;
    }
    const has_measured_nested_row = for (blocks[0..count]) |block| {
        if (block.precise_ordinary_text or ((block.flex_item or block.precise_ordinary_row) and block.flex_row != null and block.flex_row.?.direction == .row)) break true;
    } else false;
    for (plans[0..count], geometry[0..count], blocks[0..count], 0..) |plan, box, block, i| {
        if (plan.style.text_wrap_style == .balance and plan.white_space != .nowrap and plan.white_space != .pre and block.text.len != 0) {
            // Balance cannot repartition a complete one-line text run.
            // Require actual measured shaping and no continuation or
            // overflow before using this equality, never a selector guess.
            if (!standards_body or receipt == null or plan.white_space != .normal or
                block.font == null or box.line_count != 1 or box.visible_text_overflow or
                box.continuations != null or next.lines[box.first_line].font == null or
                next.lines[box.first_line].byte_end - next.lines[box.first_line].byte_start != block.text.len)
                return error.UnsupportedTextWrapBalance;
        }
        if (block.font) |font| if (font.trim != null) {
            if (box.line_count != 1 or box.visible_text_overflow or box.continuations != null or
                next.lines[box.first_line].byte_start != 0 or
                next.lines[box.first_line].byte_end != block.text.len) return error.UnsupportedTextBoxLine;
        };
        if (block.font) |font| {
            if (font.calibrated_baseline_64 != null) {
                const ink = font.face.positioned_inline_ink orelse unreachable;
                const pad = block.padding orelse layout.Insets{};
                const edge = block.border_edges orelse layout.Insets{};
                const inner = if (box.horizontal) |horizontal| horizontal.content_px64 else (box.rect.width -| (pad.left + pad.right + edge.left + edge.right + 2 * block.border_width)) * layout.subpixels_per_px;
                if (ink.right > inner or box.line_count != 1)
                    return error.UnsupportedAtomicInlineScope;
            }
        }
        if (plan.closed_select) {
            const pad = block.padding orelse return error.UnsupportedClosedSelectScope;
            const edge = block.border_edges orelse layout.Insets{};
            const inner = box.rect.width -| (pad.left + pad.right + edge.left + edge.right);
            if (box.line_count != 1) return error.UnsupportedClosedSelectTextFit;
            const line = next.lines[box.first_line];
            if (line.byte_end - line.byte_start != block.text.len or line.font == null or
                line.font.?.advance_64 > inner * layout.subpixels_per_px)
                return error.UnsupportedClosedSelectTextFit;
        }
        if (plan.clipped_initial_indent != null) {
            if (box.line_count != 0 or (positioned_runs[i] != null and
                (block.font == null or block.font.?.face.clipped_run_right_ink_64 == null)))
                return error.UnsupportedTextIndent;
        }
        var proved_reshaped_wrap = false;
        if (plan.clipped_initial_indent == null) if (positioned_runs[i]) |positions| {
            if (box.line_count != 1 or next.lines[box.first_line].byte_start != 0 or
                next.lines[box.first_line].byte_end != block.text.len)
            {
                // First production consumer: an ordinary, directly owned,
                // definite-width leaf. A detached menu still has to prove
                // its ownership, actual used width and atomic publication.
                if (!fixed_stock_interaction or !fixed_capture_attributes or !standards_body or !capturedWrapDefiniteWidth(plan.style) or
                    plan.white_space != .normal or box.visible_text_overflow or box.continuations != null or
                    plan.block or plan.flex_item or plan.grid_item != null or plan.flow_parent != null or plan.generated or
                    plan.closed_select or plan.inline_bands_anchor != null or plan.navigation_href != null or plan.anonymous_body or
                    !isDirectBodyChild(doc, plan.id - 1, body_index) or
                    ((plan.style.position orelse .static) != .static and !unshiftedRelativeCapturedText(plan.style)) or
                    (plan.style.overflow_x orelse .visible) != .visible or (plan.style.overflow_y orelse .visible) != .visible)
                    return error.UnsupportedCapturedAsciiWrapping;
                if (plan.style.width.? == .percent) {
                    const owner = body_flow orelse return error.UnsupportedCapturedAsciiWrapping;
                    const content = if (box.horizontal) |hor| hor.content_px64 else box.rect.width * layout.subpixels_per_px;
                    const padding = block.padding orelse layout.Insets{};
                    const edges = block.border_edges orelse layout.Insets{};
                    if (content != owner.width * layout.subpixels_per_px or padding.left != 0 or padding.right != 0 or
                        edges.left != 0 or edges.right != 0 or block.border_width != 0)
                        return error.UnsupportedCapturedAsciiWrapping;
                }
                const provider = prefs.text_metrics orelse return error.UnsupportedCapturedAsciiWrapping;
                const strut = ownerComputed(plan, states, body_strut);
                const face = if (block.font) |f| f.face.face_id else return error.UnsupportedCapturedAsciiWrapping;
                try proveCapturedAsciiWrap(provider, .{
                    .family = strut.style.font_family, .font_px = strut.font_px, .weight = weightFor(strut),
                    .letter_spacing_px = plan.style.letter_spacing orelse 0,
                    .ligatures = strut.style.font_variant_ligatures orelse .normal, .features = usedFontFeatures(strut),
                    .text = block.text,
                }, positions, next.lines[box.first_line..][0..box.line_count], face);
                // Keep the measured line box and text origins intact. A
                // prepared-byte-bound model may replace the generic strut's
                // baseline only inside this scoped wrapped stock route.
                if (block.font) |metrics| if (metrics.face.pinned_capture_integral_baseline) {
                    const calibrated = try measuredAtomicStrut(metrics.*);
                    for (next.lines[box.first_line..][0..box.line_count]) |*line| {
                        const f = if (line.font) |*value| value else return error.UnsupportedCapturedAsciiWrapping;
                        if (f.line_height_64 != metrics.advanceY() or calibrated.above > f.line_height_64)
                            return error.UnsupportedCapturedAsciiWrapping;
                        f.baseline_64 = @as(i64, f.top_64) + calibrated.above;
                    }
                };
                proved_reshaped_wrap = true;
            }
        };
        if (block.font != null) {
            for (next.lines[box.first_line..][0..box.line_count]) |line| {
                const line_font = line.font.?;
                var x_64 = line_font.x_64;
                var spaces: u32 = 0;
                var j = line.byte_start;
                while (j < line.byte_end) {
                    const cluster = block.clusterAt(j) orelse return error.UnsupportedText;
                    const absolute = spans[i].start + j;
                    next.glyph_origins_64[absolute] = x_64 + line_font.afterWordSpaces(spaces);
                    if (positioned_runs[i]) |positions| {
                        const pen = positions[j].draw_pen_65536 - if (proved_reshaped_wrap) positions[line.byte_start].draw_pen_65536 else 0;
                        if (line_font.justification_slots != 0 or pen / 1024 + line_font.x_64 != x_64)
                            return error.UnsupportedCapturedAsciiShaping;
                        next.glyph_draw_sub64[absolute] = @intCast(pen % 1024);
                        if (positions[j].substitute_glyph != 0) {
                            if (cluster.byte_len != 1 or block.text[j] < '!' or block.text[j] > '~')
                                return error.UnsupportedFontFeatureScope;
                            try next.appendAsciiSubstitution(absolute, positions[j].substitute_glyph);
                        }
                    }
                    if (cluster.byte_len > 1) {
                        if (next.unicode_glyph_count == next.unicode_glyphs.len) return error.InputLimit;
                        var glyph = block.unicodeGlyphAt(j) orelse return error.UnsupportedText;
                        if (next.unicode_glyph_count > 0 and next.unicode_glyphs[next.unicode_glyph_count - 1].byte_start >= absolute)
                            return error.UnsupportedText;
                        glyph.byte_start = absolute;
                        next.unicode_glyphs[next.unicode_glyph_count] = glyph;
                        next.unicode_glyph_count += 1;
                    }
                    x_64 += cluster.advance_64;
                    spaces += @intFromBool(block.text[j] == ' ');
                    j += cluster.byte_len;
                }
            }
        }
        var bg_svg_bytes: [4096]u8 = undefined;
        const resolved_background = bg: {
            if (!hasBackgroundImage(plan.style) or hiddenVisibility(plan.style)) break :bg null;
            const hosted = plan.style.background_image.?.hosted_svg;
            const light_hosted_control = plan.clipped_control_label and placements[i].position == .absolute and
                hosted != null and prefs.color == .light and (plan.style.color_scheme orelse .light) == .light;
            if (receipt == null or !standards_body or !fixed_stock_interaction or
                plan.generated or ((plan.block or box.actionable) and !light_hosted_control) or plan.svg_picture != null or
                (plan.style.opacity orelse 1) != 1 or hasTranslation(plan.style))
                return error.UnsupportedBackgroundSvgScope;
            const border = if (plan.border_edges) |edges| edges.widths() else layout.Insets{
                .top = plan.style.border_width orelse 0,
                .right = plan.style.border_width orelse 0,
                .bottom = plan.style.border_width orelse 0,
                .left = plan.style.border_width orelse 0,
            };
            if (plan.style.background_image.?.conic) |gradient| {
                if (!std.meta.eql(border, layout.Insets{}) or percentagePaddingFor(plan.style).any() or
                    (plan.style.background_clip orelse .border_box) != .border_box or
                    (plan.style.background_attachment orelse .scroll) != .scroll or
                    box.continuations != null or box.horizontal != null or box.precise != null or
                    box.rect.width == 0 or box.rect.height == 0 or
                    @as(u64, box.rect.width) * box.rect.height > 24576)
                    return error.UnsupportedBackgroundSvgScope;
                if (plan.style.background_size) |size| {
                    const raw = cascade.StaticBackground.trim(size.raw);
                    if (!std.ascii.eqlIgnoreCase(raw, "auto") and !std.ascii.eqlIgnoreCase(raw, "cover") and
                        !std.ascii.eqlIgnoreCase(raw, "auto auto")) return error.UnsupportedBackgroundSvgScope;
                }
                // The gradient's image size equals its positioning area;
                // an explicit offset is not projected onto that area.
                if (plan.style.background_position != null) return error.UnsupportedBackgroundSvgScope;
                if (plan.style.background_repeat) |tile_repeat| {
                    const raw = cascade.StaticBackground.trim(tile_repeat.raw);
                    if (!std.ascii.eqlIgnoreCase(raw, "repeat") and !std.ascii.eqlIgnoreCase(raw, "no-repeat"))
                        return error.UnsupportedBackgroundSvgScope;
                }
                const radii = try cascade.PaintRadius.resolve(plan.style.paintRadii(), @floatFromInt(box.rect.width), @floatFromInt(box.rect.height));
                for (radii) |corner| if (corner.x != radii[0].x or corner.y != corner.x or corner.x != @round(corner.x))
                    return error.UnsupportedBackgroundSvgScope;
                next.background_svgs[i] = .{ .conic = .{ .gradient = gradient, .rect = box.rect, .radius = @intFromFloat(radii[0].x) } };
                break :bg null;
            }
            if (hosted) |bytes| break :bg if (light_hosted_control)
                try static_svg_background.realizeLightHostedControl(plan.style, box, border, plan.paint_font_px, plan.paint_root_font_px, bytes)
            else
                try static_svg_background.realizeHosted(plan.style, box, border, plan.paint_font_px, plan.paint_root_font_px, bytes, null);
            const attachment = plan.style.background_attachment orelse .scroll;
            if (plan.style.background_image.?.repeating_diagonal_315) |ink| {
                if (attachment == .fixed) {
                    if (!root_viewport_overflow_visible or plan.id == 0 or plan.id > doc.nodes.len)
                        return error.UnsupportedBackgroundSvgScope;
                    var ancestor: ?u16 = @intCast(plan.id - 1);
                    while (ancestor) |n| : (ancestor = doc.nodes[n].parent) {
                        const parent_style = states[n].computed.style;
                        const containment = parent_style.contain orelse cascade.Containment{};
                        if (hasTranslation(parent_style) or (parent_style.filter != null and parent_style.filter.? != .none) or
                            containment.layout or containment.paint or sizeContainer(parent_style))
                            return error.UnsupportedBackgroundSvgScope;
                    }
                }
                next.background_svgs[i] = .{ .diagonal = try static_svg_background.realizeRepeatDiagonal(
                    plan.style,
                    box,
                    border,
                    plan.paint_font_px,
                    plan.paint_root_font_px,
                    plan.color,
                    ink,
                    options,
                ) };
                break :bg null;
            }
            if (attachment != .scroll) return error.UnsupportedBackgroundSvgScope;
            break :bg try static_svg_background.realize(plan.style, box, border, plan.paint_font_px, plan.paint_root_font_px, plan.color, &bg_svg_bytes);
        };
        if (resolved_background) |effect| {
            next.background_svgs[i] = .{ .svg = .{ .graphic = try next.internSvg(&effect.picture), .rect = effect.rect } };
        }
        const orthogonal_overlay: ?OrthogonalOverlay = if (plan.orthogonal_overlay) |paint| overlay: {
            if (box.continuations != null or box.actionable or box.line_count != 0 or box.horizontal != null)
                return error.UnsupportedClipPathGeometry;
            const vertical = box.precise orelse layout.VerticalGeometry{ .y_64 = box.rect.y * 64, .height_64 = box.rect.height * 64 };
            if (vertical.height_64 != paint.height * 64 + @as(i64, paint.top) * 64)
                return error.UnsupportedClipPathGeometry;
            const r: cascade.OrthogonalClip.Box64 = .{
                .x = @intCast(box.rect.x * 64),
                .y = @as(i32, @intCast(vertical.y_64)) + paint.top * 64,
                .width = box.rect.width * 64,
                .height = paint.height * 64,
            };
            for (geometry[0..count], plans[0..count], 0..) |other, other_plan, other_i| {
                if (other_i == i or other.rect.width == 0 or other.rect.height == 0 or hiddenVisibility(other_plan.style)) continue;
                const position = other_plan.style.position orelse .static;
                if (other_i < i and position != .fixed and position != .sticky and !position.outOfFlow()) continue;
                const oy = if (other.precise) |v| @as(i64, v.y_64) else @as(i64, other.rect.y) * 64;
                const oh = if (other.precise) |v| @as(i64, v.height_64) else @as(i64, other.rect.height) * 64;
                const ox = if (other.horizontal) |v| @as(i64, v.x_px64) else @as(i64, other.rect.x) * 64;
                const ow = if (other.horizontal) |v| @as(i64, v.width_px64) else @as(i64, other.rect.width) * 64;
                if (r.x < ox + ow and ox < @as(i64, r.x) + r.width and r.y < oy + oh and oy < @as(i64, r.y) + r.height)
                    return error.UnsupportedClipPathGeometry;
            }
            break :overlay .{ .clip = try paint.shape.resolve(r), .rect = r, .color = paint.color };
        } else null;
        const inline_bands: ?cascade.StaticBackground.HorizontalBands.PaintList = if (plan.inline_bands_anchor) |anchor_source| bands: {
            if (box.line_count != 1 or box.continuations != null or box.visible_text_overflow or box.actionable or plan.first_letter != null)
                return error.UnsupportedInlineBandScope;
            const line = next.lines[box.first_line];
            const glyph = line.font orelse return error.UnsupportedInlineBandScope;
            if (line.byte_start != 0 or line.byte_end != block.text.len or block.inline_metric_runs.len != 0 or positioned_runs[i] == null)
                return error.UnsupportedInlineBandScope;
            const face = (block.font orelse return error.UnsupportedInlineBandScope).face;
            const above = (face.ascent_64 + 32) / 64;
            const below = (face.descent_64 + 32) / 64;
            const inline_box: cascade.StaticBackground.HorizontalBands.Rect = .{
                .x = @as(f64, @floatFromInt(glyph.x_64)) / 64,
                .y = @as(f64, @floatFromInt(glyph.baseline_64)) / 64 - @as(f64, @floatFromInt(above)),
                .w = @as(f64, @floatFromInt(glyph.advance_64)) / 64,
                .h = @floatFromInt(above + below),
            };
            const recipe = states[anchor_source].computed.style;
            const pos = recipe.background_position.?;
            const xy = if (pos.horizontal == .position) pos.horizontal.position else cascade.StaticBackground.HorizontalBands.parsePosition(pos.raw) catch return error.UnsupportedInlineBandScope;
            const size = try bandBackgroundSize(recipe.background_size.?.raw);
            const placed = cascade.StaticBackground.HorizontalBands.place(recipe.background_image.?.horizontal.image, xy, inline_box, size[0], size[1]) catch return error.UnsupportedInlineBandScope;
            // Certified paint is a whole uniform tile intersection, or no
            // paint. Internal antialiased mixed stop boundaries need a
            // separate raster witness before admission.
            if (placed.count != 0 and (placed.count != 1 or placed.items[0].rect.x != inline_box.x or
                placed.items[0].rect.w != inline_box.w)) return error.UnsupportedInlineBandScope;
            break :bands placed;
        } else null;
        const border_image: ?BorderImagePaint = if (plan.style.border_image_source) |image_source| switch (image_source) {
            .none => null,
            .bands => |recipe| parse_image: {
                const slice = plan.style.border_image_slice orelse return error.UnsupportedBorderImageGeometry;
                if (slice != .number or plan.generated or plan.block or box.continuations != null or
                    box.horizontal != null or hasTranslation(plan.style) or !cascade.PaintRadius.squareAll(plan.style.paintRadii()) or
                    (plan.style.background_clip orelse .border_box) != .border_box or plan.style.box_shadow != null)
                    return error.UnsupportedBorderImageGeometry;
                const full = if (box.precise) |v| v.snapRect(box.rect.x, box.rect.width) else box.rect;
                const e = if (plan.border_edges) |edges| edges.widths() else layout.Insets{
                    .top = plan.style.border_width orelse 0,
                    .right = plan.style.border_width orelse 0,
                    .bottom = plan.style.border_width orelse 0,
                    .left = plan.style.border_width orelse 0,
                };
                const edges = cascade.BorderImageBands.edgeRects(recipe, .{
                    .x = @intCast(full.x),
                    .y = @intCast(full.y),
                    .width = full.width,
                    .height = full.height,
                }, .{ e.top, e.right, e.bottom, e.left }, slice.number) catch return error.UnsupportedBorderImageGeometry;
                break :parse_image .{ .edges = edges, .color = .{
                    .r = recipe.ink[0],
                    .g = recipe.ink[1],
                    .b = recipe.ink[2],
                } };
            },
        } else null;
        const inline_underline = if (inline_underline_runs) |scopes| scopes[i] else null;
        if (plan.inline_underline_anchor != null) {
            const run = inline_underline orelse return error.UnsupportedInlineUnderlineScope;
            // This renderer represents a single continuous physical inline
            // fragment. Never extend a stroke across a wrap or across the
            // preceding/succeeding owner's content.
            var local = false;
            for (next.lines[box.first_line..][0..box.line_count]) |line| {
                if (line.byte_start <= run.start and line.byte_end >= run.end and line.font != null and
                    line.font.?.justification_slots == 0 and !box.visible_text_overflow and box.continuations == null) local = true;
            }
            if (!local) return error.UnsupportedInlineUnderlineScope;
        }
        const relative_grid_parent = parent: {
            const owner = plan.grid_owner orelse break :parent null;
            break :parent if (plans[owner].owned_zero_offset_grid) owner else null;
        };
        const capped_paint_parent = paint: {
            const owner = plan.admitted_flex_owner orelse break :paint null;
            break :paint if (plans[owner].capped_nested_row) owner else null;
        };
        next.boxes[i] = .{
            .programmatic_viewport_fixed = prefs.plain_root_programmatic and placements[i].position == .fixed,
            .inline_underline = inline_underline,
            .border_image = border_image,
            .inline_bands = inline_bands,
            .orthogonal_overlay = orthogonal_overlay,
            .geometry = if (plan.style.pointer_events == .none or hiddenVisibility(plan.style)) noPointerAction(box) else box,
            .color = plan.color,
            .source_node = if (plan.generated) 0 else plan.id,
            .control = plan.block,
            .disabled = plan.disabled,
            .column_rule = if (plan.columns != null) try mapColumnRule(plan.style, plan.color) else null,
            .background_color = if (resolved_background) |bg| bg.bottom orelse plan.style.background_color else plan.style.background_color,
            .hidden_box_paint = hiddenVisibility(plan.style),
            .paint_sticky_inset_band = sticky_inset_band[i],
            .inline_svg_line = plan.inline_svg_line,
            .snap_rectangular_css_paint = has_measured_nested_row and !plan.block and !plan.generated and
                box.continuations == null and resolved_background == null and !hasTranslation(plan.style) and
                ((plan.style.opacity orelse 1) == 1 or plan.passive_flex_rule) and !plan.style.hasCornerPaint() and plan.style.box_shadow == null and
                !hiddenVisibility(plan.style),
            .outline = if (hiddenVisibility(plan.style)) null else try mapOutline(plan.style, plan.color),
            .exterior_shadow = if (plan.style.box_shadow) |shadow| switch (shadow) {
                .exterior => |v| v,
                else => null,
            } else null,
            .inset_shadow = if (plan.style.box_shadow) |shadow| switch (shadow) {
                .none, .exterior => null,
                .inset => |v| v,
            } else null,
            .border_color = plan.style.border_color,
            .border_width = plan.style.border_width orelse 0,
            .border_edges = plan.border_edges,
            .radii = plan.style.paintRadii(),
            .background_clip = plan.style.background_clip orelse .border_box,
            .used_padding = box.resolved_percent_padding orelse block.padding orelse .{ .top = options.padding, .right = options.padding, .bottom = options.padding, .left = options.padding },
            .opacity = plan.style.opacity orelse 1,
            .underline = plan.style.text_decoration_line == .underline,
            .underline_offset = plan.style.text_underline_offset orelse .auto,
            .underline_thickness = plan.style.text_decoration_thickness orelse .auto,
            .underline_color = if (plan.style.text_decoration_color) |ink| switch (ink) {
                .current_color => null,
                .rgba => |color| color,
            } else null,
            .cursor = plan.style.cursor,
            .paint_order = if (owned_static_stack[i]) |rank|
                rank
            else if (inFixedGroup(fixed_group, i))
                placements[fixed_group.?.first].paintOrder()
            else if (hasTranslation(plan.style) and placements[i].position == .static)
                1
            else if (sticky_flex_owners[i]) |owner|
                next.boxes[owner].paint_order
            else if (capped_paint_parent) |owner|
                next.boxes[owner].paint_order
            else if (relative_grid_parent) |owner|
                next.boxes[owner].paint_order
            else if (placements[i].position == .static and plan.flow_parent != null)
                next.boxes[plan.flow_parent.?].paint_order
            else
                placements[i].paintOrder(),
        };
        next.spans[i] = spans[i];
        if (plan.navigation_href) |href| try next.appendNavigationHref(i, href);
        if (plan.clipped_action_name) |name| try next.appendClippedActionName(i, name);
        if (plan.inline_svg_child != null and (plan.inline_svg_line == null or block.text.len != 0))
            return error.UnsupportedInlineSvg;
        if (plan.svg_picture) |picture| {
            if (plan.replaced_block_size) |dims| {
                const width = if (box.horizontal) |m| m.width_px64 else box.rect.width * 64;
                const height = if (box.precise) |m| m.height_64 else box.rect.height * 64;
                if (width != dims.width * 64 or height != dims.height_64 or box.actionable)
                    return error.UnsupportedHtmlImageSizing;
            }
            if (plan.inline_svg_line) |line| {
                const width = if (box.horizontal) |h| h.width_px64 else box.rect.width * layout.subpixels_per_px;
                const height = if (box.precise) |v| v.height_64 else box.rect.height * layout.subpixels_per_px;
                if (width != line.width64() or height != line.line_height_64)
                    return error.UnsupportedSvgFlexViewport;
            } else if (plan.flex_item) {
                // Extract uses a proved CSS-sized replaced viewport. Do not
                // rescale a path when independently computed flex shrink/grow
                // changed that viewport until corresponding SVG used-size
                // semantics are modeled. Pixel projection alone is not proof.
                const expected_width = plan.style.width.?.px * layout.subpixels_per_px;
                const expected_height = fixedHeight(plan.style.height).? * layout.subpixels_per_px;
                const width = if (box.horizontal) |h| h.width_px64 else box.rect.width * layout.subpixels_per_px;
                const height = if (box.precise) |v| v.height_64 else box.rect.height * layout.subpixels_per_px;
                if (width != expected_width or height != expected_height) return error.UnsupportedSvgFlexViewport;
            }
            try next.appendSvg(i, picture, plan.flex_item and plan.inline_svg_line == null);
            if (plan.replaced_block_size != null and plan.style.object_fit == .cover)
                next.svg_graphics[i].?.cover = true;
        }
    }
    if (responsive_table) |*table| {
        const marker = geometry[table.plan];
        const vertical = marker.precise orelse layout.VerticalGeometry.fromRect(marker.rect);
        if (marker.actionable or marker.line_count != 0 or ResponsiveTable.usedWidth(marker) != table.width_64 or
            vertical.height_64 != table.height * table_unit) return error.UnsupportedResponsiveTableScope;
        const horizontal = marker.horizontal orelse layout.HorizontalGeometry{
            .x_px64 = marker.rect.x * table_unit,
            .content_px64 = marker.rect.width * table_unit,
            .width_px64 = marker.rect.width * table_unit,
        };
        const resolved = TableAt{
            .x_64 = horizontal.x_px64,
            .y_64 = vertical.y_64,
            .width_64 = table.width_64,
            .scrollport_block_64 = vertical.height_64,
        };
        const exact = try table.compose(allocator, proof_storage.allocator(), doc, indexes, sheet, implied_shell, variable_storage.allocator(), options, prefs.text_metrics.?, loaded_ahem, attrs != null, prefs.html_character_reference, resolved);
        if (exact.result.document_height != table.height or exact.result.document_height_64 != null)
            return error.UnsupportedResponsiveTableScope;
        try table.publish(next, exact, resolved);
    }
    if (nested_table) |table| {
        if (fixed_row_count != 0 or any_positioned) return error.UnsupportedNestedTableScope;
        try table.publish(next, geometry[0..count], blocks[0..count], options);
    }
    if (control_group) |group| try group.publish(next, geometry[group.owner], options);
    if (icon_control) |staged| try staged.publish(next, geometry[staged.owner], options);
    for (fixed_rows[0..fixed_row_count]) |row| {
        if (!root_viewport_overflow_visible or !(body_flow orelse return error.UnsupportedFixedScope).viewport_overflow_visible)
            return error.UnsupportedFixedScope;
        try row.publish(next, options);
    }
    if (inline_atom_count != 0) {
        if (any_positioned or nested_table != null or responsive_table != null or fixed_row_count != 0 or
            control_group != null or icon_control != null or isolation_host_count != 0)
            return error.UnsupportedAtomicInlineScope;
        for (next.boxes[0..count]) |box| {
            if (box.outline != null or box.exterior_shadow != null or box.inset_shadow != null or
                box.opacity != 1 or box.orthogonal_overlay != null)
                return error.UnsupportedAtomicInlineScope;
        }
        for (inline_atom_rows[0..inline_atom_count]) |row| try row.publish(next, options);
    }
    if (isolation_host_count != 0) {
        certifyUnchangedIsolation(doc, next, plans[0..count], isolation_hosts[0..isolation_host_count]) catch |err| {
            if (!fixed_stock_interaction or !try publishOpaqueIsolationOrder(doc, next, plans[0..count], placements[0..count], isolation_hosts[0..isolation_host_count]))
                return err;
        };
    }
    for (plans[0..count], placements[0..count], 0..) |plan, placement, i| {
        if (!plan.clipped_control_label or placement.position != .absolute) continue;
        const control = next.boxes[i];
        const rect = control.geometry.visible orelse return error.UnsupportedPositionActions;
        for (next.boxes[0..next.result.boxes_written], 0..) |above, j| {
            if (i == j or above.paint_order < control.paint_order or
                (above.paint_order == control.paint_order and j < i)) continue;
            if (above.geometry.visible) |visible| if (intersects(rect, visible))
                return error.UnsupportedPositionActions;
        }
    }
    out.* = next.*;
}

fn inFixedGroup(group: anytype, i: usize) bool {
    const bounds = group orelse return false;
    return i >= bounds.first and i < bounds.end;
}

fn fixedSubtreeStyle(style: cascade.Style) bool {
    const contain = style.contain orelse cascade.Containment{};
    return stickyViewportVisible(style) and !hiddenVisibility(style) and (style.opacity orelse 1) == 1 and
        !hasTranslation(style) and style.transform == null and style.translate == null and !sizeContainer(style) and
        !contain.layout and !contain.paint and style.clip == null and style.clip_path == null and
        (style.filter == null or style.filter.? == .none) and style.backdrop_filter == null and
        style.outline_style == null and style.box_shadow == null and !hasBackgroundImage(style) and style.direction != .rtl;
}

fn fixedSubtreeAncestors(doc: dom.Document, states: []const State, source_id: usize) bool {
    var ancestor = doc.nodes[source_id].parent;
    var saw_body = false;
    while (ancestor) |index| : (ancestor = doc.nodes[index].parent) {
        const style = states[index].computed.style;
        const name = doc.nodes[index].value;
        if ((!normalBlockTag(name) and !isAny(name, &.{ "html", "body" })) or
            (style.display != null and style.display != .block) or
            (style.position orelse .static) != .static or style.z_index != null or
            (style.float orelse .none) != .none or style.hasColumns() or !fixedSubtreeStyle(style))
            return false;
        saw_body = saw_body or dom.eq(name, "body");
    }
    return saw_body;
}

fn isolationAncestry(doc: dom.Document, ancestor: usize, child: usize) bool {
    var at = doc.nodes[child].parent;
    while (at) |i| : (at = doc.nodes[i].parent) {
        if (i == ancestor) return true;
    }
    return false;
}

fn containmentRect(outer: layout.Rect, inner: layout.Rect) bool {
    return outer.x <= inner.x and outer.y <= inner.y and
        @as(u64, outer.x) + outer.width >= @as(u64, inner.x) + inner.width and
        @as(u64, outer.y) + outer.height >= @as(u64, inner.y) + inner.height;
}

/// A new stacking context may reorder ink against outside content. Flat
/// source paint is equivalent only for disjoint paint bounds (or an
/// unchanged earlier plain ancestor backdrop). No blend mode is admitted.
fn certifyUnchangedIsolation(doc: dom.Document, page: *const Frame, plans: []const Plan, hosts: []const usize) !void {
    const boxes = page.boxes[0..page.result.boxes_written];
    if (plans.len != boxes.len) return error.UnsupportedIsolationScope;
    var budget: usize = 4 * 4096;
    for (hosts) |host| {
        var carrying = false;
        var in: [layout.max_blocks]bool = @splat(false);
        var plain_background: [layout.max_blocks]bool = @splat(false);
        var paints: [layout.max_blocks]bool = @splat(false);
        for (boxes, 0..) |box, i| {
            const source = box.source_node;
            if (source == 0 or source > doc.nodes.len or doc.nodes[source - 1].kind != .element or box.intrinsic_overlay)
                return error.UnsupportedIsolationScope;
            const node = source - 1;
            if (node == host) carrying = true;
            in[i] = node == host or isolationAncestry(doc, host, node);
            if (in[i] and box.paint_order < 0) return error.UnsupportedIsolationScope;
            if (box.geometry.visible == null and !box.geometry.visible_text_overflow and box.outline == null and box.exterior_shadow == null) continue;
            if (box.geometry.continuations != null or box.geometry.visible_text_overflow or
                box.outline != null or box.exterior_shadow != null or box.underline or box.column_rule != null)
                return error.UnsupportedIsolationScope;
            paints[i] = box.geometry.line_count != 0 or box.background_color != null or box.border_edges != null or box.border_width != 0 or
                box.control or page.svg_graphics[i] != null or page.background_svgs[i] != null;
            plain_background[i] = isolationAncestry(doc, node, host) and box.background_color != null and !box.control and
                box.geometry.line_count == 0 and box.opacity == 1 and box.border_edges == null and box.border_width == 0 and
                box.inset_shadow == null and page.background_svgs[i] == null and page.svg_graphics[i] == null;
        }
        if (!carrying) return error.UnsupportedIsolationScope;
        for (boxes, 0..) |outside, j| {
            if (in[j] or !paints[j]) continue;
            const outside_visible = outside.geometry.visible orelse return error.UnsupportedIsolationScope;
            for (boxes, 0..) |inside, i| {
                if (!in[i] or !paints[i]) continue;
                if (budget == 0) return error.UnsupportedIsolationScope;
                budget -= 1;
                const inside_visible = inside.geometry.visible orelse return error.UnsupportedIsolationScope;
                if (plain_background[j] and containmentRect(outside_visible, inside_visible) and
                    (outside.paint_order < inside.paint_order or (outside.paint_order == inside.paint_order and j < i))) continue;
                // This particular SVG uses the owner's complete
                // block viewport, whose emitted <svg> clips paint. Allow
                // one extra pixel on each edge for snap/projection before
                // considering it disjoint from another known envelope.
                const inside_viewport = plans[i].fixed_block_svg and page.svg_graphics[i] != null;
                const outside_viewport = plans[j].fixed_block_svg and page.svg_graphics[j] != null;
                if ((inside_viewport or outside_viewport) and inside.geometry.line_count == 0 and
                    outside.geometry.line_count == 0 and page.background_svgs[i] == null and page.background_svgs[j] == null and
                    (page.svg_graphics[i] == null or inside_viewport) and (page.svg_graphics[j] == null or outside_viewport) and
                    svgViewportInkDisjoint(inside_visible, outside_visible))
                    continue;
                // Plain rectangles have no out-of-box ink. The current
                // direct glyph and SVG painters do not furnish a suitable
                // cross-context ink envelope (including glyph overhangs).
                if (inside.geometry.line_count != 0 or outside.geometry.line_count != 0 or
                    page.svg_graphics[i] != null or page.svg_graphics[j] != null or
                    page.background_svgs[i] != null or page.background_svgs[j] != null)
                    return error.UnsupportedIsolationInkBounds;
                if (clippedContainedRect(inside_visible, outside_visible) == null) continue;
                return error.UnsupportedIsolationOverlap;
            }
        }
    }
}

fn svgViewportInkDisjoint(first: layout.Rect, second: layout.Rect) bool {
    const bleed: u64 = 2; // one snapped edge from each certified envelope
    return @as(u64, first.x) + first.width + bleed <= second.x or @as(u64, second.x) + second.width + bleed <= first.x or
        @as(u64, first.y) + first.height + bleed <= second.y or @as(u64, second.y) + second.height + bleed <= first.y;
}

const opaque_isolation = @import("opaque_isolation_order.zig");

/// CSS stacking can replace the conservative overlap witness for a wholly
/// opaque rectangle scene. This path neither changes geometry or hit order
/// nor treats a non-rectangular primitive as a simple fill.
fn publishOpaqueIsolationOrder(doc: dom.Document, page: *Frame, plans: []const Plan, placements: []const positioned.Placement, hosts: []const usize) !bool {
    const boxes = page.boxes[0..page.result.boxes_written];
    if (boxes.len != plans.len or plans.len != placements.len or boxes.len > opaque_isolation.max_items or
        page.backdrop != null or page.result.lines_written != 0) return false;
    var entries: [opaque_isolation.max_items]opaque_isolation.Entry = undefined;
    var ranks: [opaque_isolation.max_items]u16 = undefined;
    var sources: [max_snapshot_nodes]?usize = @splat(null);
    var represented_hosts: usize = 0;
    var previous_source: usize = 0;
    for (boxes, plans, placements, 0..) |box, plan, placement, i| {
        const source = box.source_node;
        const style = plan.style;
        if (source == 0 or source <= previous_source or source > doc.nodes.len or source != plan.id or
            doc.nodes[source - 1].kind != .element or box.geometry.actionable or box.control or box.intrinsic_overlay or
            box.opacity != 1 or box.hidden_box_paint or box.underline or !cascade.PaintRadius.squareAll(box.radii) or
            box.inset_shadow != null or box.exterior_shadow != null or box.outline != null or box.column_rule != null or
            box.border_edges != null or box.border_width != 0 or box.orthogonal_overlay != null or
            page.svg_graphics[i] != null or page.background_svgs[i] != null or
            box.geometry.line_count != 0 or box.geometry.continuations != null or box.geometry.visible_text_overflow or
            (box.background_color != null and box.background_color.?.a != 255) or
            style.filter != null or style.backdrop_filter != null or style.clip != null or style.clip_path != null or
            hasTranslation(style) or plan.flex_item or plan.flex_row != null or plan.grid_template != null or
            plan.columns != null or (style.float orelse .none) != .none or placement.sticky_port != .visible)
            return false;
        previous_source = source;
        const isolation = style.isolation == .isolate;
        if (isolation) represented_hosts += 1;
        var parent_node = doc.nodes[source - 1].parent;
        var parent: ?usize = null;
        while (parent_node) |node| : (parent_node = doc.nodes[node].parent) {
            if (sources[node]) |at| {
                parent = at;
                break;
            }
        }
        sources[source - 1] = i;
        const has_context = isolation or placement.position == .fixed or placement.position == .sticky or
            (placement.level != null and placement.position != .static);
        entries[i] = .{
            .parent = parent,
            .phase = if (has_context) .context else if (placement.position == .static) .normal else .positioned_auto,
            .level = if (placement.position != .static) (placement.level orelse 0) else 0,
        };
    }
    if (represented_hosts != hosts.len) return false;
    for (hosts) |host| if (sources[host] == null) return false;
    opaque_isolation.schedule(entries[0..boxes.len], ranks[0..boxes.len]) catch return false;
    for (boxes, ranks[0..boxes.len]) |*box, rank| box.paint_order = rank;
    return true;
}

const test_options: layout.Options = .{ .width = 128, .height = 192 };
const a = std.testing.allocator;

test "real HTML style blocks in source order, independent specificity and inline properties" {
    var frame: Frame = .{};
    try build(a,
        \\<HTML><HEAD><STYLE data-x=">">#saved { color: #101010; } .later {color:#ffffff;}</STYLE>
        \\<style>.later {color:#003344;display:none;}</style></HEAD><body>
        \\<BUTTON ID=saved CLASS=later STYLE='display: block'>Save</BUTTON>
        \\<button class=later>Hidden</button>
        \\<button class=later style="display:block;color:#445566">Other</button>
        \\<P class=later style="display:block">Text</P></body></HTML>
    , test_options, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    try std.testing.expectEqual(cascade.Color{ .r = 0x10, .g = 0x10, .b = 0x10 }, frame.boxes[0].color.?);
    try std.testing.expectEqual(cascade.Color{ .r = 0x44, .g = 0x55, .b = 0x66 }, frame.boxes[1].color.?);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0x33, .b = 0x44 }, frame.boxes[2].color.?);
    try std.testing.expectEqualStrings("Save", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expectEqual(frame.boxes[0].geometry.id, frame.hit(8, 8).?);
    try std.testing.expect(!frame.boxes[2].geometry.actionable);
}

test "a hidden subtree cannot bring back geometry or actions and disabled controls are painted" {
    var frame: Frame = .{};
    try build(a, "<style>.gone{display:none}</style><main class=gone><button style='display:block'>Lost</button></main><section hidden><button>Lost again</button></section><fieldset disabled><button>Inert</button></fieldset><button>Ready</button>", test_options, &frame);
    try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Inert", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expect(frame.boxes[0].geometry.visible != null);
    try std.testing.expect(!frame.boxes[0].geometry.actionable);
    try std.testing.expect(frame.boxes[0].control and frame.boxes[0].disabled);
    try std.testing.expect(frame.boxes[1].geometry.actionable);
    try std.testing.expectEqual(@as(?u32, null), frame.hit(8, 8));
}

test "inherited color and normalized nested text survive source replacement" {
    var frame: Frame = .{};
    var bytes = "<section style='color:#abcdef'><p> Hello <span>world</span>    again </p></section>".*;
    try build(a, &bytes, test_options, &frame);
    @memset(&bytes, 0);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    const box = frame.boxes[0];
    try std.testing.expectEqual(cascade.Color{ .r = 0xab, .g = 0xcd, .b = 0xef }, box.color.?);
    try std.testing.expectEqualStrings("Hello world again", frame.label(box.geometry.id).?);
    try std.testing.expectEqual(box.geometry.id, frame.lines[0].node_id);
    try std.testing.expectEqual(@as(?[]const u8, null), frame.label(100));
}

test "duplicate attrs are first-wins, quoted > stays in its own attribute" {
    var frame: Frame = .{};
    try build(a, "<style>#on.a{display:block}button{display:none}</style><button data-x=' > color: red ' id=on id=off class='a b' CLASS=c>Chosen</button>", test_options, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Chosen", frame.label(frame.boxes[0].geometry.id).?);
}

test "inert style lookalikes and non-CSS style types are not collected" {
    var frame: Frame = .{};
    try build(a, "<!--<style>p{display:none}</style>--><template><style>p{display:none}</style></template><style type='text/example'>invalid</style><script>const sample = '<style>p{display:none}</style>';</script><p>Kept</p>", test_options, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Kept", frame.label(frame.boxes[0].geometry.id).?);
}

test "invalid stylesheet, media, nested styling and inline syntax preserve last frame" {
    var frame: Frame = .{};
    try build(a, "<button>Original</button>", test_options, &frame);
    try std.testing.expectError(error.InvalidSyntax, build(a, "<style>p {</style><style>color:#000000}</style><p>new</p>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedMedia, build(a, "<style media=\"(min-width:4ch)\">p{display:none}</style><p>new</p>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedExternalStylesheet, build(a, "<link rel='alternate STYLESHEET' href='fixture.css'>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedNestedStyle, build(a, "<button><span style='white-space:pre'>new</span></button>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedInlineSyntax, build(a, "<button style='display:none}'>new</button>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedPreservedTab, build(a, "<section style='white-space:pre'><p>\tnew</p></section>", test_options, &frame));
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Original", frame.label(frame.boxes[0].geometry.id).?);
}

test "global stylesheet, inline, and token capacities are enforced before commit" {
    var frame: Frame = .{};
    const inline_large = "<p style='" ++ @as([max_inline + 1]u8, @splat(32)) ++ "'>new</p>";
    try std.testing.expectError(error.InlineStyleLimit, build(a, inline_large, test_options, &frame));
    const sheet = "<style>" ++ @as([cascade.max_source / 2 + 1]u8, @splat(32)) ++ "</style>";
    try std.testing.expectError(error.SourceLimit, build(a, sheet ++ sheet ++ "<p>new</p>", test_options, &frame));
    const rule = "p{color:#000000}";
    const half = "<style>" ++ repeat(rule, cascade.max_rules / 2 + 1) ++ "</style>";
    try std.testing.expectError(error.RuleLimit, build(a, half ++ half ++ "<p>new</p>", test_options, &frame));
    try std.testing.expectError(error.ElementLimit, build(a, "<p class='" ++ repeat("x ", cascade.max_element_classes + 1) ++ "'>new</p>", test_options, &frame));
    try std.testing.expectEqual(@as(usize, 0), frame.result.boxes_written);
}

fn repeat(comptime token: []const u8, comptime n: usize) [token.len * n]u8 {
    var out: [token.len * n]u8 = undefined;
    for (0..n) |i| @memcpy(out[i * token.len ..][0..token.len], token);
    return out;
}

test "HTML text entity decoding occurs before whitespace normalization and not as markup" {
    var frame: Frame = .{};
    try build(a, "<button>Tom &amp; Jerry &#x3c; safe &#32; text</button>", test_options, &frame);
    try std.testing.expectEqualStrings("Tom & Jerry < safe text", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expectError(error.UnsupportedTextEntity, build(a, "<p>&nbsp;</p>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedTextEntity, build(a, "<p>&#0;</p>", test_options, &frame));
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
}

test "scrolling changes visible hit coordinates without changing document geometry or IDs" {
    var first: Frame = .{};
    var second: Frame = .{};
    const source = "<style>button{color:#010203}</style><p>Intro</p><button>Action</button>";
    try build(a, source, .{ .width = 128, .height = 36 }, &first);
    try build(a, source, .{ .width = 128, .height = 36, .scroll_y = 30 }, &second);
    try std.testing.expectEqualDeep(first.boxes[1].geometry.rect, second.boxes[1].geometry.rect);
    try std.testing.expectEqual(first.boxes[1].geometry.id, second.boxes[1].geometry.id);
    try std.testing.expectEqual(@as(?u32, null), first.hit(8, 8));
    try std.testing.expectEqual(second.boxes[1].geometry.id, second.hit(8, 8).?);
}

test "allocator exhaustion and unsupported element geometry leave a prior frame intact" {
    var frame: Frame = .{};
    try build(a, "<p>Prior</p>", test_options, &frame);
    var tiny: [16]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&tiny);
    try std.testing.expectError(error.OutOfMemory, build(fixed.allocator(), "<p>new</p>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedElement, build(a, "<p>First<img>Second</p>", test_options, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
}

test "viewport-dependent style attributes feed the real cascade" {
    const source = "<style media=print>not applied</style>" ++
        "<style media='screen and (orientation:portrait)'>button{display:none}</style>" ++
        "<style media='print,(min-width:128px)'>button{color:#102030}</style><button>Submit</button>";
    var frame: Frame = .{};
    try build(a, source, .{ .width = 128, .height = 64 }, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqual(cascade.Color{ .r = 0x10, .g = 0x20, .b = 0x30 }, frame.boxes[0].color.?);
    try build(a, source, test_options, &frame);
    try std.testing.expectEqual(@as(usize, 0), frame.result.boxes_written);
}

test "display block only structural ancestor does not acquire a leaf box" {
    var frame: Frame = .{};
    try build(a, "<style>.shown{display:block}</style><section class=shown><button>Kept</button></section>", test_options, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Kept", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expectError(error.NestedLayoutBlock, build(a, "<section style='margin:2px'><button>Cannot nest styled owned boxes</button></section>", test_options, &frame));
    try std.testing.expectEqualStrings("Kept", frame.label(frame.boxes[0].geometry.id).?);
}

test "an authored padding longhand only replaces its own compositor side" {
    var frame: Frame = .{};
    try build(a, "<button style='width:40px;padding-left:12px;padding-top:0'>Go</button>", .{ .width = 128, .height = 96, .padding = 7 }, &frame);
    try std.testing.expectEqual(layout.Rect{ .x = 8, .y = 8, .width = 59, .height = 23 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(layout.Rect{ .x = 20, .y = 8, .width = 16, .height = 16 }, frame.lines[0].rect);
}

test "ancestor computed color and inline paint runs preserve text layout and action labels" {
    var frame: Frame = .{};
    try build(a, "<style>.owner{color:red}.accent{all:inherit;color:green}</style><button class=owner>red <span class=accent>green</span> red</button>", test_options, &frame);
    const box = frame.boxes[0];
    try std.testing.expect(box.control);
    try std.testing.expectEqualStrings("red green red", frame.label(box.geometry.id).?);
    try std.testing.expectEqual(@as(usize, 1), frame.text_color_run_count);
    const red: cascade.Color = .{ .r = 255, .g = 0, .b = 0 };
    const green: cascade.Color = .{ .r = 0, .g = 128, .b = 0 };
    try std.testing.expectEqual(@as(?cascade.Color, red), frame.textColorAt(0, 0));
    try std.testing.expectEqual(@as(?cascade.Color, green), frame.textColorAt(0, 4));
    try std.testing.expectEqual(@as(?cascade.Color, green), frame.textColorAt(0, 8));
    try std.testing.expectEqual(@as(?cascade.Color, red), frame.textColorAt(0, 10));
}

test "computed percentage and width constraints produce visible control geometry" {
    var frame: Frame = undefined;
    const source = "<style>button{width:75%;max-width:50%;box-sizing:border-box;padding:4px 6px}</style><button>Go</button>";
    try build(a, source, .{ .width = 416, .height = 90 }, &frame);
    try std.testing.expectEqual(layout.Rect{ .x = 8, .y = 8, .width = 200, .height = 24 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(layout.Rect{ .x = 14, .y = 12, .width = 16, .height = 16 }, frame.lines[0].rect);
    try std.testing.expect(frame.boxes[0].geometry.actionable);
}

test "supports conditions use actual cascade capabilities and preserve declaration order" {
    var frame: Frame = .{};
    try build(a, "<style>p{background:red} /* conditional */ @supports (background:green) and (not (width:compute( 2px + 2px ))){p{background:green}} @supports (display:flex) or (height:unsupported){p{background:blue}}</style><p>Yes</p>", test_options, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].background_color.?);
    try std.testing.expectError(error.UnsupportedSupports, build(a, "<style>@supports (background:green) and (height:2px) or (height:3px){p{color:red}}</style><p>Yes</p>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedSupports, build(a, "<style>@supports not selector(p){p{color:red}}</style><p>Yes</p>", test_options, &frame));
}

test "signed horizontal margins offset the box and retain its authored width" {
    var frame: Frame = .{};
    try build(a, "<style>button{width:80px;margin:0 -4px 0 -3px}</style><button>Go</button>", test_options, &frame);
    try std.testing.expectEqual(@as(u32, 5), frame.boxes[0].geometry.rect.x);
    try std.testing.expectEqual(@as(u32, 88), frame.boxes[0].geometry.rect.width);
    try std.testing.expectError(error.InvalidMetrics, build(a, "<button style='width:80px;margin-left:-9px'>Go</button>", test_options, &frame));
    try build(a, "<button style='width:80px;margin-top:-1px'>Go</button>", test_options, &frame);
    try std.testing.expectEqual(@as(u32, test_options.outer - 1), frame.boxes[0].geometry.rect.y);
    try std.testing.expectError(error.InputLimit, build(a, "<button style='width:80px;margin-top:-9px'>Go</button>", test_options, &frame));
}

test "nested declaration tokens and computed custom values reach layout and Burin paint metadata" {
    var frame: Frame = .{};
    try build(a, "<style>body{--seed:green;--shared:var(--seed)}p{--seed:red;--n:40px;color:var(--shared,(;));width:var(--n)} @supports (color:var(--seed,(;))){p{background:var(--shared)}} </style><p>A</p>", test_options, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].color.?);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].background_color.?);
    try std.testing.expectEqual(@as(u32, 48), frame.boxes[0].geometry.rect.width);
}

fn expectScratchFailureAtomic(allocator: std.mem.Allocator, source: []const u8) !void {
    var frame: Frame = .{};
    try build(a, "<button>Prior</button>", test_options, &frame);
    const prior = frame.boxes[0];
    build(allocator, source, test_options, &frame) catch |err| {
        try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
        try std.testing.expectEqualDeep(prior.geometry, frame.boxes[0].geometry);
        try std.testing.expectEqualStrings("Prior", frame.label(prior.geometry.id).?);
        return err;
    };
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Next", frame.label(frame.boxes[0].geometry.id).?);
}

fn wideFixture(allocator: std.mem.Allocator, count: usize) ![]u8 {
    const start = "<div hidden>";
    const child = "<span></span>";
    const end = "</div><button>Next</button>";
    const suffix = start.len + count * child.len;
    const source = try allocator.alloc(u8, suffix + end.len);
    @memcpy(source[0..start.len], start);
    for (0..count) |i| @memcpy(source[start.len + i * child.len ..][0..child.len], child);
    @memcpy(source[suffix..], end);
    return source;
}

test "injected allocation failures preserve prior paint beyond old snapshot node limit" {
    const source = try wideFixture(a, 1100);
    defer a.free(source);
    try std.testing.checkAllAllocationFailures(a, expectScratchFailureAtomic, .{@as([]const u8, source)});
}

test "a snapshot node above the independent cap preserves prior paint" {
    var frame: Frame = .{};
    try build(a, "<button>Prior</button>", test_options, &frame);
    const source = try wideFixture(a, max_snapshot_nodes - 2);
    defer a.free(source);
    try std.testing.expectError(error.NodeLimit, build(a, source, test_options, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
}

test "visible inline SVG is a paint gap, not silently omitted" {
    var frame: Frame = .{};
    try std.testing.expectError(error.UnsupportedInlineSvg, build(a, "<svg><path d='M0 0'/></svg>", test_options, &frame));
    try build(a, "<svg hidden><path d='M0 0'/></svg><p>Text</p>", test_options, &frame);
    try std.testing.expectEqualStrings("Text", frame.labels[0..frame.used]);
}

test "failed linked integrity keeps the caller's previously committed frame" {
    const Fixture = struct {
        fn load(_: *anyopaque, _: []const u8, _: usize) anyerror![]const u8 {
            return "p{color:#14568b}";
        }
    };
    var frame: Frame = .{};
    try build(a, "<p>Previously committed</p>", test_options, &frame);
    var context: u8 = 0;
    const loader: StylesheetLoader = .{ .ctx = &context, .load = Fixture.load };
    const changed = "<link rel=stylesheet href=fixture.css integrity=sha384-6TIZFHaSUUmMQHvLKw1OikiO7kflRxDoG+YJJSqCBWDA/0N0GeRZS+VvQyDO6oYg><p>Must not publish</p>";
    try std.testing.expectError(error.StylesheetIntegrityMismatch, buildWithStyles(a, changed, test_options, loader, &frame));
    try std.testing.expectEqualStrings("Previously committed", frame.labels[0..frame.used]);
}

test "dormant before and after do not alter geometry labels or action IDs" {
    var baseline: Frame = .{};
    var observed: Frame = .{};
    try build(a, "<style>button{color:red}</style><button>Ready</button>", test_options, &baseline);
    try build(a, "<style>button{color:red}button::before{content:''}button::before{content:none}button::after{content:'text';display:none}p::before{content:''}</style><button>Ready</button>", test_options, &observed);
    try std.testing.expectEqual(baseline.result.boxes_written, observed.result.boxes_written);
    try std.testing.expectEqualDeep(baseline.boxes[0].geometry, observed.boxes[0].geometry);
    try std.testing.expectEqualStrings("Ready", observed.label(observed.boxes[0].geometry.id).?);
    try std.testing.expectEqual(baseline.hit(8, 8), observed.hit(8, 8));
}

test "visible generated boxes fail atomically, including empty content and implied shell" {
    var frame: Frame = .{};
    try build(a, "<button>Ready</button>", test_options, &frame);
    const original = frame.boxes[0].geometry;
    const cases = [_][]const u8{
        "<style>button::before{content:''}</style><button>New</button>",
        "<style>button::after{content:'text'}</style><button>New</button>",
        "<style>body::before{content:''}</style><button>New</button>",
        "<style>html::after{content:''}</style><body><button>New</button></body>",
    };
    for (cases) |source| {
        try std.testing.expectError(error.UnsupportedGeneratedBox, build(a, source, test_options, &frame));
        try std.testing.expectEqualDeep(original, frame.boxes[0].geometry);
        try std.testing.expectEqualStrings("Ready", frame.label(original.id).?);
    }
}

test "hidden origin and hidden enclosing subtree suppress generated boxes" {
    var frame: Frame = .{};
    try build(a, "<style>section::before,.off::after{content:''}.off{display:none}</style><section hidden><section>Hidden</section></section><button class=off>Also hidden</button><button>Ready</button>", test_options, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Ready", frame.label(frame.boxes[0].geometry.id).?);
}

test "simple generated blocks paint in tree order without DOM action IDs" {
    const opt: layout.Options = .{ .width = 128, .height = 192, .outer = 0, .padding = 0, .gap = 0 };
    const source =
        "<style>main::before{content:'';display:block;width:15px;height:6px;background:red}" ++
        "main::after{content:var(--generated);display:block;width:20px;height:5px;background:green}" ++
        "main{--generated:''}button{width:40px;height:20px;margin:0}</style>" ++
        "<main><button>Ready</button></main>";
    var frame: Frame = .{};
    try build(a, source, opt, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    const before, const button, const after = .{ frame.boxes[0], frame.boxes[1], frame.boxes[2] };
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 0, .width = 15, .height = 6 }, before.geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 6, .width = 40, .height = 20 }, button.geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 26, .width = 20, .height = 5 }, after.geometry.rect);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, before.background_color.?);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, after.background_color.?);
    try std.testing.expect(before.source_node == 0 and after.source_node == 0);
    try std.testing.expect(!before.geometry.actionable and !after.geometry.actionable and button.geometry.actionable);
    try std.testing.expect(frame.hit(2, 2) == null and frame.hit(2, 27) == null);
    try std.testing.expectEqual(button.geometry.id, frame.hit(2, 9).?);
    try std.testing.expectEqualStrings("Ready", frame.label(button.geometry.id).?);
    try std.testing.expectEqualStrings("", frame.label(before.geometry.id).?);
}

test "nested generated after boxes close inner before outer and before next sibling" {
    const opt: layout.Options = .{ .width = 128, .height = 192, .outer = 0, .padding = 0, .gap = 0 };
    const source =
        "<style>div::after,main::after{content:'';display:block;width:10px;height:5px;background:red}" ++
        "main::after{background:blue}</style><main><div></div></main><button>Next</button>";
    var frame: Frame = .{};
    try build(a, source, opt, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[0].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 5), frame.boxes[1].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 10), frame.boxes[2].geometry.rect.y);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, frame.boxes[0].background_color.?);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 255 }, frame.boxes[1].background_color.?);
    try std.testing.expectEqualStrings("Next", frame.label(frame.boxes[2].geometry.id).?);
}

test "fixed-offset scroll behavior is opt-in and preserves actual styling and offset" {
    const source = "<!doctype html><style>html{scroll-behavior:smooth!important}p{color:red;scroll-behavior:revert-layer}</style><p style='scroll-behavior:inherit; background:blue'>Test</p>";
    var opt = test_options;
    opt.scroll_y = 2;
    var frame: Frame = .{};
    try std.testing.expectError(error.UnsupportedProperty, build(a, source, opt, &frame));
    var trace: Certification = .{};
    try buildWithPreferences(a, source, opt, .{ .scroll_behavior = .static_fixed_offset }, null, &trace, &frame);
    try std.testing.expectEqual(@as(usize, 3), trace.fixed_scroll_declarations);
    try std.testing.expectEqualStrings("static-css-admission-v1/fixed-scroll-offset", trace.scope);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, frame.boxes[0].color.?);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 255 }, frame.boxes[0].background_color.?);
    try std.testing.expectEqual(frame.boxes[0].geometry.rect.y - 2, frame.boxes[0].geometry.visible.?.y);
    var other: Certification = .{};
    const other_source = "<!doctype html><style>html{scroll-behavior:auto  !important}p{color:red;scroll-behavior:revert-layer}</style><p style='scroll-behavior:inherit; background:blue'>Test</p>";
    try buildWithPreferences(a, other_source, opt, .{ .scroll_behavior = .static_fixed_offset }, null, &other, &frame);
    try std.testing.expect(!std.mem.eql(u8, &trace.source_sha256, &other.source_sha256));
}

test "fixed-offset projection never touches nested tokens or other properties" {
    var source = " p {--token:';scroll-behavior:bad;';scroll-BEHAVIOR:AuTo ! IMPORTANT;color:red}".*;
    try std.testing.expectEqual(@as(usize, 1), try projectFixedScrollSheet(&source));
    try std.testing.expect(std.mem.indexOf(u8, &source, "--token:';scroll-behavior:bad;'") != null);
    try std.testing.expect(std.mem.indexOf(u8, &source, "color:red") != null);
    try std.testing.expect(std.mem.indexOf(u8, &source, "scroll-BEHAVIOR") == null);
}

test "fixed-offset snapshot refuses unhandled scroll behavior and retains prior frame" {
    var frame: Frame = .{};
    try build(a, "<p>Prior</p>", test_options, &frame);
    const prior = frame.boxes[0].geometry.id;
    const prefs: Preferences = .{ .scroll_behavior = .static_fixed_offset };
    try std.testing.expectError(error.UnsupportedScrollBehaviorValue, buildWithPreferences(a, "<style>p{scroll-behavior:var(--motion)}</style><p>New</p>", test_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedScrollBehaviorValue, buildWithPreferences(a, "<p style='scroll-behavior:smooth extra'>New</p>", test_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedScrollBehaviorFeatureQuery, buildWithPreferences(a, "<style>@supports (scroll-behavior:smooth){p{color:red}}</style><p>New</p>", test_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedProperty, buildWithPreferences(a, "<style>p{scroll-behavior:auto;unknown-test:red}</style><p>New</p>", test_options, prefs, null, null, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(prior).?);
}

const body_fixture_options: layout.Options = .{ .width = 128, .height = 64, .outer = 0, .padding = 0, .gap = 0 };
const body_fixture_preferences: Preferences = .{ .body_geometry = .standards_block_fixture };

test "standards body default margins apply to implied and explicit body without action" {
    var frame: Frame = .{};
    const cases = [_][]const u8{
        "<!doctype html><style>main{height:10px;background:red}</style><main></main>",
        "<!doctype html><style>main{height:10px;background:red}</style><body><main></main></body>",
        "<!doctype html><html><head><style>main{height:10px;background:red}</style></head><body><main></main></body></html>",
    };
    for (cases) |source| {
        try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
        try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 8, .width = 112, .height = 10 }, frame.body_geometry.?);
        try std.testing.expectEqualDeep(frame.body_geometry.?, frame.boxes[0].geometry.rect);
        try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
        try std.testing.expectEqual(@as(u32, 26), frame.result.document_height);
        try std.testing.expect(frame.hit(8, 8) == null);
    }
}

test "standards body asymmetric margins padding and fixed content dimensions translate child" {
    const source = "<!doctype html><style>body{margin:1px 2px 3px 4px;padding:5px 6px 7px 8px;width:62px;height:32px;background:blue}main{height:10px;background:red}</style><main></main>";
    var frame: Frame = .{};
    var trace: Certification = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, &trace, &frame);
    try std.testing.expectEqualStrings("static-css-admission-v1/standards-body", trace.scope);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 4, .y = 1, .width = 76, .height = 44 }, frame.body_geometry.?);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 12, .y = 6, .width = 62, .height = 10 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 255 }, frame.canvas_color.?);
    try std.testing.expectEqual(@as(u32, 48), frame.result.document_height);
}

test "standards body border-box subtracts padding and shrinks percentage child basis" {
    const source = "<!doctype html><style>body{margin:0;padding:4px;width:80px;height:40px;box-sizing:border-box}main{width:50%;height:8px;background:red}</style><main></main>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 0, .width = 80, .height = 40 }, frame.body_geometry.?);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 4, .y = 4, .width = 36, .height = 8 }, frame.boxes[0].geometry.rect);
}

test "standards body fixed-offset clipping translates action but leaves stable ID" {
    const source = "<!doctype html><style>body{margin:12px}button{width:48px;height:20px;margin:0}</style><button>Go</button>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    const id = frame.boxes[0].geometry.id;
    var shifted = body_fixture_options;
    shifted.scroll_y = 16;
    try buildWithPreferences(a, source, shifted, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 12, .y = 0, .width = 48, .height = 16 }, frame.boxes[0].geometry.visible.?);
    try std.testing.expectEqual(@as(?u32, id), frame.hit(12, 0));
}

test "standards body rejects flow overflow root geometry and unmodeled nested margins" {
    var frame: Frame = .{};
    const baseline = "<!doctype html><style>main{height:8px;background:red}</style><main></main>";
    try buildWithPreferences(a, baseline, body_fixture_options, body_fixture_preferences, null, null, &frame);
    const prior = frame.body_geometry.?;
    try std.testing.expectError(error.UnsupportedBodyGeometryOverflow, buildWithPreferences(a, "<!doctype html><style>body{height:1px}main{height:8px}</style><main></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedBodyGeometryRoot, buildWithPreferences(a, "<!doctype html><style>html{margin:1px}</style><main></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedNestedFlow, buildWithPreferences(a, "<!doctype html><style>section{position:relative}main{height:8px;margin:1px}</style><section><main></main></section>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedBodyAnonymousLine, buildWithPreferences(a, "<!doctype html>Text", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectEqualDeep(prior, frame.body_geometry.?);
}

test "standards body options and syntax reject unsupported layouts while legacy stays opt-in" {
    var frame: Frame = .{};
    try std.testing.expectError(error.UnsupportedBodyGeometryOptions, buildWithPreferences(a, "<!doctype html><main></main>", test_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedBodyGeometryDocument, buildWithPreferences(a, "<main></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try buildWithPreferences(a, "<!doctype html><style>body{width:50%}</style><main></main>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 64), frame.body_geometry.?.width);
    try build(a, "<!doctype html><main></main>", body_fixture_options, &frame);
    try std.testing.expect(frame.body_geometry == null);
}

test "line height layout refuses a different used value in both profiles" {
    var frame: Frame = .{};
    const source = "<!doctype html><style>body{line-height:1.25}p{margin:0}</style><p>Text</p>";
    try std.testing.expectError(error.UnsupportedLineHeightMetrics, build(a, source, test_options, &frame));
    try std.testing.expectError(error.UnsupportedLineHeightMetrics, buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame));
    const exact = "<!doctype html><style>body{line-height:100%}p{margin:0}</style><p>Text</p>";
    try buildWithPreferences(a, exact, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 16), frame.lines[0].rect.height);
}

test "explicit body inline declarations win and hidden body has no geometry" {
    var frame: Frame = .{};
    const visible = "<!doctype html><style>body{margin:7px}main{width:12px;height:4px}</style><body style='margin-left:1px'><main></main></body>";
    try buildWithPreferences(a, visible, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 1, .y = 7, .width = 120, .height = 4 }, frame.body_geometry.?);
    try buildWithPreferences(a, "<!doctype html><body hidden><button>Hidden</button></body>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expect(frame.body_geometry == null and frame.result.boxes_written == 0);
}

test "owner line-height strut cannot be hidden by descendant reset" {
    var frame: Frame = .{};
    try std.testing.expectError(error.UnsupportedLineHeightMetrics, build(a, "<p style='line-height:24px'><span style='line-height:16px'>Text</span></p>", test_options, &frame));
}

test "opaque root owns canvas and opaque body paints only clipped border box" {
    const source = "<!doctype html><style>html{background:black}body{background:#808000;margin:8px;padding:4px;width:40px;height:20px}main{height:10px;background:lime}</style><main></main>";
    var frame: Frame = .{};
    var viewport = body_fixture_options;
    viewport.scroll_y = 14;
    try buildWithPreferences(a, source, viewport, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 0 }, frame.canvas_color.?);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 8, .width = 48, .height = 28 }, frame.body_geometry.?);
    try std.testing.expectEqualDeep(BodyPaint{ .rect = .{ .x = 8, .y = 0, .width = 48, .height = 22 }, .color = .{ .r = 128, .g = 128, .b = 0 } }, frame.body_paint.?);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expect(frame.hit(10, 2) == null);
    viewport.scroll_y = 36;
    try buildWithPreferences(a, source, viewport, body_fixture_preferences, null, null, &frame);
    try std.testing.expect(frame.body_geometry != null and frame.body_paint == null);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 0 }, frame.canvas_color.?);
}

test "body background propagation is decided by authored root background not UA canvas" {
    const source = "<!doctype html><style>html{color-scheme:dark}body{background:white;width:40px;height:20px}</style><body></body>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 255, .b = 255 }, frame.canvas_color.?);
    try std.testing.expect(frame.body_paint == null);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 8, .width = 40, .height = 20 }, frame.body_geometry.?);
    try std.testing.expectEqual(@as(usize, 0), frame.result.boxes_written);
}

test "hidden body color neither propagates to canvas nor paints locally" {
    const source = "<!doctype html><style>html{background:red}body{background:white}</style><body hidden><button>Hidden</button></body>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, frame.canvas_color.?);
    try std.testing.expect(frame.body_geometry == null and frame.body_paint == null and frame.result.boxes_written == 0);
}

test "body backdrop respects independent CSS cascade and does not survive next frame" {
    const source =
        "<!doctype html><html><head><style>" ++
        ":root{--root-paint:#000080;background:var(--root-paint)}" ++
        "body{background:#008080;width:50px;height:30px}body.theme{background:red!important}" ++
        "</style></head><body class=theme style='background:blue'></body></html>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 128 }, frame.canvas_color.?);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, frame.body_paint.?.color);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 8, .width = 50, .height = 30 }, frame.body_paint.?.rect);
    try buildWithPreferences(a, "<!doctype html><style>html{background:green}</style><main></main>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.canvas_color.?);
    try std.testing.expect(frame.body_paint == null);
}

test "hidden root suppresses authored canvas color and used color-scheme" {
    var frame: Frame = .{};
    const cases = [_][]const u8{
        "<!doctype html><style>html{display:none;color-scheme:dark;background:red}body{background:blue}</style><body></body>",
        "<!doctype html><html><head><style>html{display:none;color-scheme:dark;background:red}body{background:blue}</style></head><body></body></html>",
    };
    for (cases) |source| {
        try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
        try std.testing.expect(frame.canvas_color == null and frame.body_paint == null and frame.body_geometry == null);
    }
}

test "unregistered inherited family fails at text and preserves prior frame" {
    var frame: Frame = .{};
    try build(a, "<p>Prior</p>", test_options, &frame);
    const old = frame.boxes[0].geometry.id;
    try std.testing.expectError(error.UnsupportedFontFamilyMetrics, build(a, "<style>body{font-family:serif}</style><p>New</p>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedFontFamilyMetrics, build(a, "<p>Text<span style='font-family:serif'></span></p>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedFontFamilyMetrics, build(a, "<button style='font-family:serif'></button>", test_options, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(old).?);
}

test "unregistered family is inert on hidden and explicit empty paint-only boxes" {
    var frame: Frame = .{};
    try buildWithPreferences(a, "<!doctype html><style>body{font-family:serif}main{width:30px;height:5px;background:red}</style><p hidden>Hidden</p><main></main>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqual(@as(usize, 0), frame.result.lines_written);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, frame.boxes[0].background_color.?);
}

const test_face_context: u8 = 0;
const test_metrics_provider: TextMetricsProvider = .{
    .ctx = &test_face_context,
    .resolve = fixtureMetricsProvider,
};

fn fixtureMetricsProvider(_: *const anyopaque, request: FontRequest) ?FaceMetrics {
    if (request.font_px != 12 or request.weight != 700) return null;
    const family = if (request.family) |stack| stack.at(0) orelse return null else return null;
    if (family != .name or !std.mem.eql(u8, family.name, "Owned Fixture")) return null;
    if (std.mem.indexOfScalar(u8, request.text, '?') != null) return null;
    var advances: [layout.ascii_printable_count]u32 = @splat(5 * layout.subpixels_per_px);
    advances['W' - ' '] = 9 * layout.subpixels_per_px;
    advances['i' - ' '] = 3 * layout.subpixels_per_px + 32;
    advances[' ' - ' '] = 2 * layout.subpixels_per_px;
    return .{ .face_id = 71, .ascent_64 = 640, .descent_64 = 192, .normal_line_height = 14, .advances_64 = advances };
}

test "trusted fixture builds wrap baseline proportional glyph origins and child flow" {
    const source =
        "<!doctype html><style>body{font-family:'Owned Fixture';font-weight:700;font-size:12px}" ++
        "p{margin:0;width:22px;line-height:16px;text-align:center}main{height:9px}</style>" ++
        "<p>Wi <span>Wi</span></p><main></main>";
    var frame: Frame = .{};
    var trace: Certification = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    try buildWithPreferences(a, source, body_fixture_options, prefs, null, &trace, &frame);
    try std.testing.expectEqualStrings("static-css-admission-v1/standards-body/trusted-typography", trace.scope);
    try std.testing.expectEqual(@as(usize, 2), frame.result.lines_written);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);
    const first, const second = .{ frame.lines[0], frame.lines[1] };
    try std.testing.expectEqual(@as(u32, 71), first.font.?.face_id);
    try std.testing.expectEqual(@as(f64, 12), first.font.?.font_px);
    try std.testing.expectEqual(@as(i64, 1248), first.font.?.baseline_64);
    try std.testing.expectEqual(@as(i64, 2272), second.font.?.baseline_64);
    try std.testing.expectEqual(@as(u32, 816), frame.glyphX64(0, 0));
    try std.testing.expectEqual(@as(u32, 1392), frame.glyphX64(0, 1));
    try std.testing.expectEqual(@as(u32, 816), frame.glyphX64(0, 3));
    try std.testing.expectEqual(@as(u32, 1392), frame.glyphX64(0, 4));
    try std.testing.expectEqualStrings("Wi Wi", frame.label(frame.boxes[0].geometry.id).?);
}

test "trusted typography requires an owned style and rejects unsupported text atomically" {
    const style =
        "<!doctype html><style>body{font-family:'Owned Fixture';font-weight:700;font-size:12px}" ++
        "p{margin:0;width:24px;text-align:end} span{font-size:10px}</style>";
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    try buildWithPreferences(a, style ++ "<p>Wi</p>", body_fixture_options, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 14), frame.lines[0].rect.height);
    try std.testing.expectEqual(@as(u32, 1248), frame.glyphX64(0, 0));
    const prior = frame.lines[0];
    try std.testing.expectError(error.UnsupportedFontFamilyMetrics, buildWithPreferences(a, style ++ "<p>Wi?</p>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedMixedFontRun, buildWithPreferences(a, style ++ "<p><span>Wi</span></p>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedTrustedLineBreak, buildWithPreferences(a, style ++ "<p>Wi<br style='font-size:10px'>Wi</p>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedTextDirection, buildWithPreferences(a, style ++ "<p dir=rtl>Wi</p>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedTrustedTypographyElement, buildWithPreferences(a, style ++ "<p><b>Wi</b></p>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedText, buildWithPreferences(a, style ++ "<p>é</p>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedTrustedTypographyScope, buildWithPreferences(a, style ++ "<p>Wi</p>", body_fixture_options, .{ .text_metrics = test_metrics_provider }, null, null, &frame));
    try std.testing.expectEqualDeep(prior, frame.lines[0]);
}

test "standards collapse matches Chromium positive sibling and through-empty fixture" {
    const source =
        "<!doctype html><style>body{margin:8px}#a{height:10px;margin:20px 0 10px}" ++
        "#e{margin:30px 0 35px}#b{height:10px;margin:25px 0 40px}</style>" ++
        "<div id=a></div><div id=e></div><div id=b></div>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 20, .width = 112, .height = 55 }, frame.body_geometry.?);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[0].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 60), frame.boxes[1].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[1].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 65), frame.boxes[2].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 115), frame.result.document_height);
}

test "body padding separates child margins and all-empty body collapses through" {
    var frame: Frame = .{};
    const padded =
        "<!doctype html><style>body{margin:8px;padding:2px 0}#e{margin:10px 0 35px}" ++
        "#a{height:10px;margin:20px 0 40px}</style><div id=e></div><div id=a></div>";
    try buildWithPreferences(a, padded, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 8, .width = 112, .height = 89 }, frame.body_geometry.?);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[0].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 45), frame.boxes[1].geometry.rect.y);
    const all_empty =
        "<!doctype html><style>body{margin:8px}#e{margin:10px 0 35px}" ++
        "#a{margin:20px 0 40px}</style><div id=e></div><div id=a></div>";
    try buildWithPreferences(a, all_empty, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 40, .width = 112, .height = 0 }, frame.body_geometry.?);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[0].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);
}

test "authored horizontal rule is an ordinary empty-content block with distinct border widths" {
    const source =
        "<!doctype html><style>body{color:red}hr{margin:12px 0;border:0;border-top:2px solid;" ++
        "border-left:4px solid transparent;color:inherit;opacity:.25}</style><hr>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    const rule = frame.boxes[0];
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 12, .width = 112, .height = 2 }, rule.geometry.rect);
    try std.testing.expectEqualDeep(BorderEdge{ .width = 2, .color = .{ .r = 255, .g = 0, .b = 0 } }, rule.border_edges.?.top);
    try std.testing.expectEqualDeep(BorderEdge{ .width = 4 }, rule.border_edges.?.left);
    try std.testing.expectEqual(@as(f64, 0.25), rule.opacity);
    try std.testing.expectEqualStrings("", frame.label(rule.geometry.id).?);
    try std.testing.expect(!rule.geometry.actionable);
}

test "horizontal rule refuses incomplete UA reset and uses default inline auto margins" {
    var frame: Frame = .{};
    try std.testing.expectError(error.UnsupportedHorizontalRuleBorder, buildWithPreferences(a, "<!doctype html><hr>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedHorizontalRuleBorder, buildWithPreferences(a, "<!doctype html><hr style='border-top:1px solid red'>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try buildWithPreferences(a, "<!doctype html><hr style='border:0;width:20px'>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 54), frame.boxes[0].geometry.rect.x);
    try buildWithPreferences(a, "<!doctype html><hr style='border:0;border-top:1px solid'>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 128, .g = 128, .b = 128 }, frame.boxes[0].border_edges.?.top.color.?);
}

test "isolated visual leaf combines fill sides and trusted text but rejects flattened opacity groups" {
    const base =
        "<!doctype html><style>body{font-family:'Owned Fixture';font-weight:700;font-size:12px}" ++
        "p{margin:0;width:42px;line-height:16px;background:green;border:1px solid red;" ++
        "border-right-width:3px;opacity:.5}</style>";
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    try buildWithPreferences(a, base ++ "<p>Wi</p>", body_fixture_options, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(f64, 0.5), frame.boxes[0].opacity);
    try std.testing.expectEqual(@as(u32, 3), frame.boxes[0].border_edges.?.right.width);
    try std.testing.expectEqual(@as(u32, 46), frame.boxes[0].geometry.rect.width);
    try std.testing.expectEqual(@as(u32, 9), frame.lines[0].rect.x);
    try std.testing.expectEqual(@as(u32, 9), frame.lines[0].rect.y);
    try std.testing.expectError(error.UnsupportedOpacityGroup, buildWithPreferences(a, base ++ "<p><span style='opacity:.8'>Wi</span></p>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedOpacityGroup, buildWithPreferences(a, "<!doctype html><section style='opacity:.5'><p>Hi</p></section>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedOpacityGroup, buildWithPreferences(a, "<!doctype html><style>body{opacity:.5}</style><main></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectEqual(@as(f64, 0.5), frame.boxes[0].opacity);
}

test "zero opacity does not remove owned control hit geometry" {
    var frame: Frame = .{};
    try buildWithPreferences(a, "<!doctype html><button style='width:32px;height:20px;opacity:0'></button>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(f64, 0), frame.boxes[0].opacity);
    try std.testing.expectEqual(@as(?u32, frame.boxes[0].geometry.id), frame.hit(9, 9));
}

fn responsiveHeadingFace(_: *const anyopaque, request: FontRequest) ?FaceMetrics {
    if (request.font_px < 30 or request.font_px > 42 or request.weight != 500 or !std.mem.eql(u8, request.text, "Wi")) return null;
    const advances: [layout.ascii_printable_count]u32 = @splat(512);
    return .{ .face_id = 37, .ascent_64 = 1536, .descent_64 = 384, .normal_line_height = 31, .advances_64 = advances };
}

test "trusted responsive heading uses actual viewport, min-width override and Chromium fractional flow" {
    const css =
        "html,body{margin:0}html{background:white}body{background:green}" ++
        "h1{margin:0;font-weight:500;line-height:1.2;font-size:calc(1.375rem + 1.5vw)}" ++
        "@media(min-width:1200px){h1{font-size:2.5rem}}main{height:2px;background:red}";
    const source = "<!doctype html><style>" ++ css ++ "</style><h1>Wi</h1><main></main>";
    const widths = [_]u32{ 639, 640, 641, 642, 768, 1199, 1200, 1400 };
    const chromium_line_heights_64 = [_]u32{ 2425, 2426, 2427, 2428, 2574, 3070, 3072, 3072 };
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = .{ .ctx = &test_face_context, .resolve = responsiveHeadingFace };
    var opt = body_fixture_options;
    for (widths, chromium_line_heights_64) |width, expected| {
        opt.width = width;
        var trace: Certification = .{};
        try buildWithPreferences(a, source, opt, prefs, null, &trace, &frame);
        try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
        try std.testing.expectEqual(@as(usize, 1), frame.result.lines_written);
        try std.testing.expectEqual(expected, frame.lines[0].font.?.line_height_64);
        try std.testing.expectEqual(expected, (frame.boxes[1].geometry.precise orelse layout.VerticalGeometry.fromRect(frame.boxes[1].geometry.rect)).y_64);
        try std.testing.expectEqual(expected + 128, (frame.body_geometry_precision orelse layout.VerticalGeometry.fromRect(frame.body_geometry.?)).height_64);
        try std.testing.expectEqual(frame.body_geometry_precision, frame.body_paint.?.precise);
        try std.testing.expectApproxEqAbs(if (width >= 1200) @as(f64, 40) else @as(f64, 22) + @as(f64, @floatFromInt(width)) * 0.015, frame.lines[0].font.?.font_px, 1e-12);
    }
}

test "trusted heading does not replace its UA weight with merely inherited author weight" {
    const base = "<!doctype html><style>body{font-weight:500}h1{margin:0;font-size:32px}</style>";
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = .{ .ctx = &test_face_context, .resolve = responsiveHeadingFace };
    try std.testing.expectError(error.UnsupportedTrustedHeadingDefaults, buildWithPreferences(a, base ++ "<h1>Wi</h1>", body_fixture_options, prefs, null, null, &frame));
    try buildWithPreferences(a, base ++ "<h1 style='font-weight:inherit;line-height:38.25px'>Wi</h1>", body_fixture_options, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 2448), frame.lines[0].font.?.line_height_64);
}

test "fractional viewport envelope does not create phantom action hit pixels" {
    const source = "<!doctype html><style>body{margin:0}h1{margin:0;font-size:32px;font-weight:500;line-height:24.25px}button{width:24px;height:20px}</style><h1>Wi</h1><button></button>";
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = .{ .ctx = &test_face_context, .resolve = responsiveHeadingFace };
    var opt = body_fixture_options;
    opt.scroll_y = 2;
    try buildWithPreferences(a, source, opt, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 22), frame.boxes[1].geometry.visible.?.y);
    try std.testing.expect(frame.hit(1, 22) == null);
    try std.testing.expectEqual(@as(?u32, frame.boxes[1].geometry.id), frame.hit(1, 23));
}

test "global box-sizing does not manufacture wrapper or inline boxes and still affects authored dimensions" {
    const source =
        "<!doctype html><style>*,::after,::before{box-sizing:border-box}body{margin:0}" ++
        "h1{margin:0;font-weight:500;font-size:32px;line-height:36px;padding:2px;width:40px}" ++
        "main{height:8px;background:red}</style>" ++
        "<section><h1><span>Wi</span></h1></section><main></main>";
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = .{ .ctx = &test_face_context, .resolve = responsiveHeadingFace };
    try buildWithPreferences(a, source, body_fixture_options, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[0].geometry.rect.width);
    try std.testing.expectEqual(@as(u32, 2), frame.lines[0].rect.x);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);
}

const journey_row_html =
    "<!doctype html><link rel=stylesheet href=cards.css><main>" ++
    "<a href='/next'>Wi</a><div class=card></div><div class=last></div>" ++
    "</main><section class=marker></section>";
const journey_row_css =
    "body{margin:0;font-family:'Owned Fixture';font-weight:700;font-size:12px}" ++
    "main{display:flex;flex-flow:row wrap;gap:3px 7px;padding:2px;background:red;align-items:start}" ++
    "a{display:block;width:62px;height:20px;color:black;text-decoration:none}" ++
    ".card{width:55px;height:15px;background:lime}.last{width:60px;height:10px;background:blue}" ++
    ".marker{height:2px;background:black}";

test "linked CSS flex layout yields real owned anchor geometry and row wrap across widths" {
    const Fixture = struct {
        count: usize = 0,
        fn load(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (!std.mem.eql(u8, href, "cards.css") or remaining < journey_row_css.len) return error.InvalidTestStylesheet;
            self.count += 1;
            return journey_row_css;
        }
    };
    var fixture: Fixture = .{};
    const loader: StylesheetLoader = .{ .ctx = &fixture, .load = Fixture.load };
    var opt = body_fixture_options;
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    prefs.navigation_links = true;
    var frame: Frame = .{};
    var receipt: Certification = .{};
    opt.width = 130;
    try buildWithPreferences(a, journey_row_html, opt, prefs, loader, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), fixture.count);
    try std.testing.expectEqual(@as(usize, 5), frame.result.boxes_written);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 0, .width = 130, .height = 37 }, frame.boxes[0].geometry.rect);
    const link = frame.boxes[1];
    try std.testing.expectEqualDeep(layout.Rect{ .x = 2, .y = 2, .width = 62, .height = 20 }, link.geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 71, .y = 2, .width = 55, .height = 15 }, frame.boxes[2].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 2, .y = 25, .width = 60, .height = 10 }, frame.boxes[3].geometry.rect);
    try std.testing.expectEqual(@as(u32, 37), frame.boxes[4].geometry.rect.y);
    try std.testing.expectEqualStrings("/next", frame.navigationHref(1).?);
    try std.testing.expectEqualStrings("Wi", frame.label(link.geometry.id).?);
    try std.testing.expectEqual(@as(?u32, link.geometry.id), frame.hit(3, 3));
    try std.testing.expect(frame.hit(64, 3) == null and frame.navigationHref(0) == null);
    try std.testing.expect(!link.control and link.geometry.actionable);
    try std.testing.expectEqual(@as(u32, 2), frame.lines[0].rect.x);

    opt.width = 220;
    receipt = .{};
    try buildWithPreferences(a, journey_row_html, opt, prefs, loader, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 2), fixture.count);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 133, .y = 2, .width = 60, .height = 10 }, frame.boxes[3].geometry.rect);
    try std.testing.expectEqual(@as(u32, 24), frame.boxes[4].geometry.rect.y);
    try std.testing.expectEqual(link.geometry.id, frame.boxes[1].geometry.id);
}

test "flex profile refuses ambiguous shape and legacy capabilities stay gated" {
    const source = "<!doctype html><style>body{margin:0}main{display:flex;gap:10px}div{width:80px;height:10px}</style><main><div></div><div></div></main>";
    var frame: Frame = .{};
    try std.testing.expectError(error.UnsupportedFlexContainer, build(a, source, test_options, &frame));
    try std.testing.expectError(error.UnsupportedFlexOverflow, buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame));
    var wide = body_fixture_options;
    wide.width = 180;
    try buildWithPreferences(a, source, wide, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 90), frame.boxes[2].geometry.rect.x);
    try buildWithPreferences(a, "<!doctype html><style>body{margin:0}main{display:flex;flex-direction:column}div{width:30px;height:10px}</style><main><div></div><div></div></main>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 10), frame.boxes[2].geometry.rect.y);
    try std.testing.expectError(error.UnsupportedFlexAnonymousItem, buildWithPreferences(a, "<!doctype html><style>main{display:flex}div{width:30px}</style><main>Anonymous<div></div></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
}

test "navigation link policy rejects unowned ambiguous destinations without changing prior frame" {
    const base = "<!doctype html><style>body{font-family:'Owned Fixture';font-weight:700;font-size:12px}a{display:block;text-decoration:none;color:red}</style>";
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    prefs.navigation_links = true;
    var frame: Frame = .{};
    var trace: Certification = .{};
    try buildWithPreferences(a, base ++ "<a href='next'>Wi</a>", body_fixture_options, prefs, null, &trace, &frame);
    const prior = frame.boxes[0].geometry.id;
    const cases = .{
        .{ error.InvalidAnchorHref, "<a href='//outside.invalid/a'>Wi</a>" },
        .{ error.DuplicateAnchorHref, "<a href='/first' HREF='/second'>Wi</a>" },
        .{ error.UnsupportedAnchorTarget, "<a href='/next' target='_blank'>Wi</a>" },
        .{ error.UnsupportedAnchorBehavior, "<a href='/next' download>Wi</a>" },
        .{ error.UnsupportedNavigationBase, "<base><a href='/next'>Wi</a>" },
        .{ error.UnsupportedNavigationLinkStyle, "<p style='margin:0'><a href='next'>Wi</a></p>" },
    };
    inline for (cases) |case| {
        trace = .{};
        try std.testing.expectError(case[0], buildWithPreferences(a, base ++ case[1], body_fixture_options, prefs, null, &trace, &frame));
        try std.testing.expectEqualStrings("next", frame.navigationHref(0).?);
        try std.testing.expectEqual(@as(?u32, prior), frame.hit(8, 8));
    }
    try std.testing.expectError(error.UnsupportedNavigationLinkScope, buildWithPreferences(a, base ++ "<a href='/next'>Wi</a>", body_fixture_options, prefs, null, null, &frame));
}

test "supported flex justify and align coordinates match owned Chromium rows" {
    const prefix = "<!doctype html><style>body{margin:0}main{display:flex;width:112px;gap:4px;";
    const suffix = "}div{width:20px;height:10px}section{width:30px;height:20px}</style><main><div></div><section></section></main>";
    const cases = .{
        .{ "justify-content:start;align-items:start", 0, 0, 24, 0 },
        .{ "justify-content:center;align-items:center", 29, 5, 53, 0 },
        .{ "justify-content:flex-end;align-items:flex-end", 58, 10, 82, 0 },
        .{ "justify-content:space-between;align-items:stretch", 0, 0, 82, 0 },
        .{ "justify-content:right;align-items:self-end", 58, 10, 82, 0 },
    };
    var frame: Frame = .{};
    inline for (cases) |item| {
        try buildWithPreferences(a, prefix ++ item[0] ++ suffix, body_fixture_options, body_fixture_preferences, null, null, &frame);
        try std.testing.expectEqualDeep(layout.Rect{ .x = item[1], .y = item[2], .width = 20, .height = 10 }, frame.boxes[1].geometry.rect);
        try std.testing.expectEqualDeep(layout.Rect{ .x = item[3], .y = item[4], .width = 30, .height = 20 }, frame.boxes[2].geometry.rect);
    }
    const stretch = prefix ++ "align-items:stretch}div{width:20px}section{width:30px;height:20px}</style><main><div></div><section></section></main>";
    try buildWithPreferences(a, stretch, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[1].geometry.rect.height);
    try std.testing.expectError(error.UnsupportedFractionalFlexGap, buildWithPreferences(a, prefix ++ "justify-content:space-evenly" ++ suffix, body_fixture_options, body_fixture_preferences, null, null, &frame));
}

test "flat flex retains CSS safeguards for nested containers RTL and negative child margins" {
    var frame: Frame = .{};
    const css = "<!doctype html><style>main{display:flex}div{width:24px;height:8px}</style>";
    try std.testing.expectError(error.UnsupportedFlexContainer, buildWithPreferences(a, css ++ "<main><div style='display:flex'><div></div></div></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedTextDirection, buildWithPreferences(a, css ++ "<main dir=rtl><div></div></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedFlexItem, buildWithPreferences(a, css ++ "<main><div style='margin-left:-2px'></div></main>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedMetadataDisplay, buildWithPreferences(a, "<!doctype html><meta style='display:block'>", body_fixture_options, body_fixture_preferences, null, null, &frame));
}

test "grouped certified positive hover pruning keeps live branches and specificity" {
    const snippet = "<!doctype html><style>" ++
        "a:not([href]):not([class]),a:not([href]):not([class]):hover{color:blue}" ++
        "p.stub,#rare:hover{background-color:red}" ++
        "p.stub.other{background-color:lime}" ++
        "</style><p id='rare' class='stub other'><a>Ready</a></p>";
    const prefs: Preferences = .{ .scroll_behavior = .static_fixed_offset, .initial_pointer_outside = true };
    var frame: Frame = .{};
    var trace: Certification = .{};
    try buildWithPreferences(std.testing.allocator, snippet, test_options, prefs, null, &trace, &frame);
    try std.testing.expectEqual(@as(usize, 2), trace.selector_branches_pruned_for_initial_pointer);
    try std.testing.expectEqual(@as(usize, 0), trace.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 3), trace.rules_admitted);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 255, .b = 0 }, frame.boxes[0].background_color.?);
    try std.testing.expectEqualStrings("Ready", frame.label(frame.boxes[0].geometry.id).?);
    trace = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(
        std.testing.allocator,
        snippet,
        test_options,
        .{ .scroll_behavior = .static_fixed_offset },
        null,
        &trace,
        &frame,
    ));
    try std.testing.expectEqualStrings("UnsupportedSelector", trace.blocked.?.reason);
    try std.testing.expectEqualStrings("Ready", frame.label(frame.boxes[0].geometry.id).?);
}

test "empty fixed-height flex forms a box under ordinary body margin collapse" {
    // General authored empty flex shape, including the relationship covered
    // by upstream flexbox_margin; the actual WPT sources are replayed separately.
    const source =
        "<!doctype html><style>div{background:black;margin:1em;height:4em;" ++
        "display:flex;justify-content:space-around}</style><div></div>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 24, .y = 16, .width = 80, .height = 64 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 16, .width = 112, .height = 64 }, frame.body_geometry.?);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqual(@as(u32, 96), frame.result.document_height);
}

test "fixed flex cross size preserves automatic align-content stretch through two rows" {
    const source =
        "<!doctype html><style>body{margin:0}main{display:flex;flex-wrap:wrap;width:100px;height:80px;gap:4px 5px;align-items:center}" ++
        "div{width:60px;height:10px}aside{width:60px;height:20px}.marker{height:2px}</style>" ++
        "<main><div></div><aside></aside></main><section class=marker></section>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 80), frame.boxes[0].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 736), frame.boxes[1].geometry.precise.?.y_64);
    try std.testing.expectEqual(@as(u32, 3104), frame.boxes[2].geometry.precise.?.y_64);
    try std.testing.expectEqual(@as(u32, 80), frame.boxes[3].geometry.rect.y);
    const insufficient =
        "<!doctype html><style>body{margin:0}main{display:flex;width:100px;height:5px}div{width:60px;height:10px}</style>" ++
        "<main><div></div></main>";
    try std.testing.expectError(error.UnsupportedFlexOverflow, buildWithPreferences(a, insufficient, body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectEqual(@as(u32, 80), frame.boxes[3].geometry.rect.y);
}

test "positive flex margins set outer geometry and definite item min/max clamp the basis" {
    const source =
        "<!doctype html><style>body{margin:0}main{display:flex;width:112px;height:40px;gap:4px}" ++
        "div{width:60px;max-width:32px;margin:5px 6px}aside{width:15px;min-width:26px;height:12px;margin:2px 3px 4px 5px}</style>" ++
        "<main><div></div><aside></aside></main>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 6, .y = 5, .width = 32, .height = 30 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 53, .y = 2, .width = 26, .height = 12 }, frame.boxes[2].geometry.rect);
}

test "space around and space evenly distribute integer outer row spacing" {
    const prefix = "<!doctype html><style>body{margin:0}main{display:flex;width:114px;gap:4px;";
    const suffix = "}div{width:20px;height:10px}section{width:30px;height:20px}</style><main><div></div><section></section></main>";
    var frame: Frame = .{};
    try buildWithPreferences(a, prefix ++ "justify-content:space-around" ++ suffix, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 15), frame.boxes[1].geometry.rect.x);
    try std.testing.expectEqual(@as(u32, 69), frame.boxes[2].geometry.rect.x);
    try buildWithPreferences(a, prefix ++ "justify-content:space-evenly" ++ suffix, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[1].geometry.rect.x);
    try std.testing.expectEqual(@as(u32, 64), frame.boxes[2].geometry.rect.x);
}

test "UA body paragraph margins apply only when unauthored and in bounded standards flow" {
    const source =
        "<!doctype html><style>section{height:5px}p{margin-top:0}</style><p>Text</p><section></section>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 8), frame.boxes[0].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);
    try build(a, source, body_fixture_options, &frame);
    try std.testing.expectEqual(@as(u32, 16), frame.boxes[1].geometry.rect.y);
    try std.testing.expectError(error.UnsupportedBodyMarginCollapse, buildWithPreferences(a, "<!doctype html><style>*{margin-top:inherit}</style><p>Text</p>", body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectError(error.UnsupportedBodyMarginCollapse, buildWithPreferences(a, "<!doctype html><p style='font-size:12.5px'></p>", body_fixture_options, body_fixture_preferences, null, null, &frame));
}

test "ordinary UA paragraph participates in actual neighboring flex flow" {
    var frame: Frame = .{};
    const text = "<!doctype html><p>Text</p><main style='width:200px;height:100px;display:flex;justify-content:stretch'><div style='width:50px;background:green'></div><div style='width:50px;background:green'></div></main>";
    var opt = body_fixture_options;
    opt.width = 240;
    try buildWithPreferences(a, text, opt, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 16), frame.boxes[0].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 48), frame.boxes[1].geometry.rect.y);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 58, .y = 48, .width = 50, .height = 100 }, frame.boxes[3].geometry.rect);
}

test "relative offsets preserve normal flow and absolute child resolves to parent padding box" {
    var frame: Frame = .{};
    try buildWithPreferences(a, "<!doctype html><style>body{margin:0}#panel{position:relative;left:3px;top:4px;width:100px;height:36px;border:2px solid blue}" ++
        "#dot{position:absolute;right:4px;bottom:5px;width:20px;height:10px;background:green}#next{width:100px;height:10px;background:red}" ++
        "</style><div id=panel><div id=dot></div></div><div id=next></div>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 3, .y = 4, .width = 104, .height = 40 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 81, .y = 27, .width = 20, .height = 10 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 40, .width = 100, .height = 10 }, frame.boxes[2].geometry.rect);
    try std.testing.expectEqual(@as(u32, 50), frame.body_geometry.?.height);
    try std.testing.expect(frame.boxes[0].paint_order > frame.boxes[2].paint_order);
}

test "absolute root inset is viewport-relative and never participates in body margin collapse" {
    var frame: Frame = .{};
    try buildWithPreferences(a, "<!doctype html><style>body{margin:8px}#a{position:absolute;top:1px;left:2px;width:30px;height:20px;background:green;z-index:-1}" ++
        "#b{width:60px;height:24px;margin-top:12px;background:blue}</style><div id=a></div><div id=b></div>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 2, .y = 1, .width = 30, .height = 20 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 12, .width = 60, .height = 24 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqual(@as(u32, 24), frame.body_geometry.?.height);
    try std.testing.expect(frame.boxes[0].paint_order < frame.boxes[1].paint_order);
}

test "auto and percentage margins use an element's actual containing width" {
    var frame: Frame = .{};
    const source = "<!doctype html><style>body{margin:auto;width:50%}section{width:32px;margin:25% 12.5% 0 auto;height:8px}</style><section></section>";
    // Fractional specified percentages are outside this bounded parser;
    // the geometric profile never silently rounds them.
    try std.testing.expectError(error.UnsupportedValue, buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame));
    const integral = "<!doctype html><style>body{margin:auto;width:50%}section{width:32px;margin:25% 25% 0 auto;height:8px}</style><section></section>";
    try buildWithPreferences(a, integral, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 48, .y = 16, .width = 32, .height = 8 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 32, .y = 16, .width = 64, .height = 8 }, frame.body_geometry.?);
}

test "nested block flow uses content origins, sibling collapse and descendants' intrinsic height" {
    const source = "<!doctype html><style>body{margin:0}.p{width:64px;padding:4px 8px;border:2px solid blue}.a{width:50%;height:8px;margin:25% auto 4px}.b{height:8px;margin:6px 0 2px}.q{height:4px}</style>" ++
        "<section class=p><div class=a></div><div class=b></div></section><div class=q></div>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(usize, 4), frame.result.boxes_written);
    const want = [_]layout.Rect{
        .{ .x = 0, .y = 0, .width = 84, .height = 52 },
        .{ .x = 26, .y = 22, .width = 32, .height = 8 },
        .{ .x = 10, .y = 36, .width = 64, .height = 8 },
        .{ .x = 0, .y = 52, .width = 128, .height = 4 },
    };
    for (want, frame.boxes[0..want.len]) |rect, box| try std.testing.expectEqualDeep(rect, box.geometry.rect);
}

test "nested flow refuses escaping margins and overflow without replacing the committed frame" {
    var frame: Frame = .{};
    try buildWithPreferences(a, "<!doctype html><div style='height:8px'></div>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    const previous = frame.boxes[0].geometry.rect;
    for ([_][]const u8{
        "<!doctype html><style>section{position:relative;width:64px}div{height:8px;margin-top:2px}</style><section><div></div></section>",
        "<!doctype html><style>section{width:64px;height:4px}div{height:16px}</style><section><div>abc</div></section>",
    }) |source| {
        try std.testing.expectError(error.UnsupportedNestedFlow, buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame));
        try std.testing.expectEqualDeep(previous, frame.boxes[0].geometry.rect);
    }
}

test "definite percentage heights use clamped parent content boxes, not viewport or padding edges" {
    var frame: Frame = .{};
    const css = "<!doctype html><style>body{height:100px;margin:0}" ++
        ".parent{height:50%;min-height:64px;max-height:40px;width:96px;padding:4px;border:2px solid black;box-sizing:border-box}" ++
        ".child{height:50%;min-height:50%;max-height:20px;width:32px}</style><div class=parent><div class=child></div></div>";
    var options = body_fixture_options;
    options.height = 128;
    try buildWithPreferences(a, css, options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 0, .width = 96, .height = 64 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 6, .y = 6, .width = 32, .height = 26 }, frame.boxes[1].geometry.rect);
}

test "normal block percentage sizing never substitutes a later intrinsic height for an indefinite parent" {
    var frame: Frame = .{};
    const css = "<!doctype html><style>body{margin:0}section{min-height:40px;width:100px}div{height:50%;min-height:10%;max-height:10%;width:24px}</style>" ++
        "<section><div></div></section>";
    try buildWithPreferences(a, css, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[0].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[1].geometry.rect.height);
}

test "minimum block height stops sibling margins from collapsing through an empty box" {
    var frame: Frame = .{};
    const css = "<!doctype html><style>body{margin:0}#a{height:8px;margin-bottom:6px}#e{height:0;min-height:2px;margin:10px 0 14px}#b{height:8px;margin-top:4px}</style>" ++
        "<div id=a></div><div id=e></div><div id=b></div>";
    try buildWithPreferences(a, css, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 18, .width = 128, .height = 2 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqual(@as(u32, 34), frame.boxes[2].geometry.rect.y);
    const capped = "<!doctype html><style>body{margin:0}.parent{max-height:10px;padding:2px}.child{height:30px}</style><div class=parent><div class=child></div></div>";
    try buildWithPreferences(a, capped, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 14), frame.boxes[0].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 32), frame.result.document_height);
    const previous = frame.result;
    const unsupported = "<!doctype html><style>body{margin:0}.parent{max-height:0}.child{height:30px}</style><div class=parent><div class=child></div></div>";
    try std.testing.expectError(error.UnsupportedNestedFlow, buildWithPreferences(a, unsupported, body_fixture_options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectEqualDeep(previous, frame.result);
}

test "nested collapsing whitespace does not create anonymous lines between blocks" {
    const css = "<!doctype html><style>body{margin:0}section{min-height:4px;width:60px}article{height:8px;margin-bottom:6px}footer{height:4px}</style>";
    var frame: Frame = .{};
    try buildWithPreferences(a, css ++ "<section>\n\t<article></article>\n </section><footer></footer>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 8), frame.boxes[0].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 14), frame.boxes[2].geometry.rect.y);
    try std.testing.expectError(error.UnsupportedNestedFlow, buildWithPreferences(a, css ++ "<section><article></article>retain me</section><footer></footer>", body_fixture_options, body_fixture_preferences, null, null, &frame));
}

fn mixedWeightFixture(_: *const anyopaque, request: FontRequest) ?FaceMetrics {
    if (request.font_px != 16 or (request.weight != 400 and request.weight != 700)) return null;
    const bold = request.weight == 700;
    var advances: [layout.ascii_printable_count]u32 = @splat(if (bold) 9 * 64 else 6 * 64);
    advances[0] = if (bold) 3 * 64 else 2 * 64;
    return .{ .face_id = if (bold) 72 else 71, .ascent_64 = 640, .descent_64 = 192, .normal_line_height = 14, .advances_64 = advances };
}

test "weights share line strut and collapsed run-boundary spaces retain their own advance" {
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = .{ .ctx = &test_face_context, .resolve = mixedWeightFixture };
    const style = "<!doctype html><style>body{margin:0}p{margin:0;width:80px;line-height:20px}</style>";
    try buildWithPreferences(a, style ++ "<p>A <strong>B </strong>C</p>", body_fixture_options, prefs, null, null, &frame);
    try std.testing.expectEqualStrings("A B C", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expectEqual(@as(u32, 71), frame.inlineGlyphFace(0, 0, 71));
    try std.testing.expectEqual(@as(u32, 71), frame.inlineGlyphFace(0, 1, 71));
    try std.testing.expectEqual(@as(u32, 72), frame.inlineGlyphFace(0, 2, 71));
    try std.testing.expectEqual(@as(u32, 72), frame.inlineGlyphFace(0, 3, 71));
    try std.testing.expectEqual(@as(u32, 71), frame.inlineGlyphFace(0, 4, 71));
    try std.testing.expectEqual(@as(u32, 8 * 64), frame.glyphX64(0, 2));
    try std.testing.expectEqual(@as(u32, 20 * 64), frame.glyphX64(0, 4));
    try std.testing.expectEqual(@as(usize, 1), frame.result.lines_written);

    try buildWithPreferences(a, style ++ "<style>strong{font-weight:inherit}</style><p>A <strong>B </strong>C</p>", body_fixture_options, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(usize, 0), frame.inline_glyph_face_count);
    try std.testing.expectEqual(@as(u32, 16 * 64), frame.glyphX64(0, 4));
}

test "absolute stretch uses original box sizing on the independent definite axis" {
    var frame: Frame = .{};
    const source = "<!doctype html><style>body{margin:0}#a{position:absolute;top:10px;bottom:30px;left:12px;width:38px;padding:4px;border:1px solid green}</style><div id=a></div>";
    const options: layout.Options = .{ .width = 200, .height = 150, .padding = 0, .gap = 0, .outer = 0 };
    try buildWithPreferences(a, source, options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 12, .y = 10, .width = 48, .height = 110 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(@as(u32, 0), frame.body_geometry.?.height);
}

test "nested relative offsets retain the original normal-flow cursor and translate the in-flow subtree" {
    var frame: Frame = .{};
    const source = "<!doctype html><style>body{margin:0}#outer{position:relative;top:20px;left:10px;width:180px;height:100px;padding:4px;border:1px solid blue}" ++
        "#inner{position:relative;top:25%;left:10%;height:40px;width:60px;background:lime}#leaf{width:20px;height:10px;background:red}" ++
        "#other{width:30px;height:25px;background:black}</style><div id=outer><div id=inner><div id=leaf></div></div></div><div id=other></div>";
    const options: layout.Options = .{ .width = 240, .height = 170, .padding = 0, .gap = 0, .outer = 0 };
    try buildWithPreferences(a, source, options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 10, .y = 20, .width = 190, .height = 110 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 33, .y = 50, .width = 60, .height = 40 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 33, .y = 50, .width = 20, .height = 10 }, frame.boxes[2].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 110, .width = 30, .height = 25 }, frame.boxes[3].geometry.rect);
}

test "absolute out-of-flow filtering remaps nested flow owners and preserves paint indices" {
    var frame: Frame = .{};
    const source = "<!doctype html><style>body{margin:0}#outside{position:absolute;left:8px;top:8px;width:30px;height:30px;background:red}" ++
        "#other{width:150px;height:60px;background:blue}#inside{position:relative;left:12px;top:8px;width:32px;height:20px;background:lime}" ++
        "</style><div id=outside></div><div id=other><div id=inside></div></div>";
    const options: layout.Options = .{ .width = 240, .height = 170, .padding = 0, .gap = 0, .outer = 0 };
    try buildWithPreferences(a, source, options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 8, .y = 8, .width = 30, .height = 30 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 0, .width = 150, .height = 60 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 12, .y = 8, .width = 32, .height = 20 }, frame.boxes[2].geometry.rect);
    try std.testing.expectEqual(@as(u32, 60), frame.body_geometry.?.height);
}

test "body anonymous inline runs join text and spans, honor breaks, and are separated by real block boxes" {
    const source = "<!doctype html><style>body{margin:0;font-family:'Owned Fixture';font-weight:700;font-size:12px;line-height:14px}span{color:green}div{height:5px;background:red}</style>" ++
        "Wi <span>Wi</span> <!-- split node --><span>Wi</span><br>Wi<div></div>" ++
        "<span>Wi</span> Wi <span hidden>SECRET</span>Wi";
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    try buildWithPreferences(a, source, body_fixture_options, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    try std.testing.expectEqual(@as(usize, 3), frame.result.lines_written);
    try std.testing.expectEqualStrings("Wi Wi Wi\nWi", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 28, .width = 128, .height = 5 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqualStrings("Wi Wi Wi", frame.label(frame.boxes[2].geometry.id).?);
    try std.testing.expectEqual(@as(u32, 33), frame.boxes[2].geometry.rect.y);
    try std.testing.expect(frame.hit(2, 2) == null);
    try std.testing.expectEqual(@as(usize, 2), frame.text_color_run_count);
}

test "body anonymous line refuses incompatible font struts and mixed controls atomically" {
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    const css = "<!doctype html><style>body{margin:0;font-family:'Owned Fixture';font-weight:700;font-size:12px}main{height:8px}button{width:40px;height:16px}</style>";
    try buildWithPreferences(a, css ++ "Stable", body_fixture_options, prefs, null, null, &frame);
    const prior = frame.boxes[0].geometry;
    try std.testing.expectError(error.UnsupportedMixedFontRun, buildWithPreferences(a, css ++ "<span style='font-size:14px'>Changed</span>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectError(error.UnsupportedBodyAnonymousLine, buildWithPreferences(a, css ++ "Inline<button></button>", body_fixture_options, prefs, null, null, &frame));
    try std.testing.expectEqualDeep(prior, frame.boxes[0].geometry);
    try std.testing.expectEqualStrings("Stable", frame.label(prior.id).?);
}

test "visible empty leaf overflow can cross its fixed parent's border without affecting normal flow" {
    const css = "<!doctype html><style>body{margin:0}section{width:40px;height:24px;border-top:1px solid red;border-bottom:4px solid red}" ++
        "div{width:40px;height:8px;margin-top:20px;background:green}footer{width:20px;height:10px;background:blue}</style>";
    var frame: Frame = .{};
    try buildWithPreferences(a, css ++ "<section><div></div></section><footer></footer>", body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 0, .width = 40, .height = 29 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 21, .width = 40, .height = 8 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 0, .y = 29, .width = 20, .height = 10 }, frame.boxes[2].geometry.rect);
    try std.testing.expectEqual(@as(u32, 39), frame.body_geometry.?.height);
}

test "visible overflow extends scroll reach but not the body or fixed parent height" {
    const css = "<!doctype html><style>body{margin:0}section{width:40px;height:24px;border:2px solid red}" ++
        "div{width:40px;height:76px;background:green}</style><section><div></div></section>";
    var frame: Frame = .{};
    var opts = body_fixture_options;
    opts.height = 20;
    opts.scroll_y = 45;
    try buildWithPreferences(a, css, opts, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 28), frame.body_geometry.?.height);
    try std.testing.expectEqual(@as(u32, 78), frame.result.document_height);
    try std.testing.expectEqual(@as(?u32, 78 * layout.subpixels_per_px), frame.result.visible_child_overflow_end_64);
    try std.testing.expectEqual(@as(?layout.Rect, null), frame.boxes[0].geometry.visible);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 2, .y = 0, .width = 40, .height = 20 }, frame.boxes[1].geometry.visible.?);
}

test "visible empty overflow stays closed with float clearance or translucent paint" {
    const head = "<!doctype html><style>body{margin:0}section{width:40px;height:24px;border:2px solid red}div{width:40px;height:76px;background:green}";
    const markup = "</style><section><div></div></section>";
    var frame: Frame = .{};
    try buildWithPreferences(a, head ++ markup, body_fixture_options, body_fixture_preferences, null, null, &frame);
    const previous = frame.result;
    for ([_]struct { rule: []const u8, expected: anyerror }{
        .{ .rule = "section{clear:left}", .expected = error.UnsupportedFloatScope },
        .{ .rule = "div{background:rgb(0 128 0 / .5)}", .expected = error.UnsupportedNestedFlow },
    }) |variant| {
        const input = try std.mem.concat(a, u8, &.{ head, variant.rule, markup });
        defer a.free(input);
        try std.testing.expectError(variant.expected, buildWithPreferences(a, input, body_fixture_options, body_fixture_preferences, null, null, &frame));
        try std.testing.expectEqualDeep(previous, frame.result);
    }
}

fn fixtureCanonicalSelectionFace(ctx: *const anyopaque, request: FontRequest) ?FaceMetrics {
    if (!request.allow_latin or !std.mem.eql(u8, request.text, "a\u{0300}Z")) return null;
    var face = fixtureMetricsProvider(ctx, request) orelse return null;
    face.unicode_count = 1;
    face.unicode[0] = .{
        .source = .ascii_base_mark_pair,
        .byte_start = 0,
        .byte_len = "a\u{0300}".len,
        .glyph_id = 391,
        .advance_64 = 5 * layout.subpixels_per_px,
    };
    return face;
}

test "render-only canonical cluster preserves the input DOM label and selects its original UTF-8 bytes" {
    const original = "a\u{0300}Z";
    var prefs = body_fixture_preferences;
    prefs.text_metrics = .{ .ctx = &test_face_context, .resolve = fixtureCanonicalSelectionFace };
    var frame: Frame = .{};
    const document =
        "<!doctype html><style>body{margin:0;font-family:'Owned Fixture';font-weight:700;font-size:12px;line-height:14px}p{margin:0}</style><p>" ++ original ++ "</p>";
    try buildWithPreferences(a, document, body_fixture_options, prefs, null, null, &frame);
    const label = frame.label(frame.boxes[0].geometry.id).?;
    try std.testing.expectEqualStrings(original, label);
    try std.testing.expect(!std.mem.eql(u8, "àZ", label));
    const glyph = frame.unicodeGlyphAt(0, 0).?;
    try std.testing.expectEqual(@as(u16, 391), glyph.glyph_id);
    try std.testing.expectEqual(@as(usize, "a\u{0300}".len), glyph.byte_len);
    try std.testing.expectEqual(null, frame.unicodeGlyphAt(0, 1));
    for (0.."a\u{0300}".len) |i| {
        const selected = frame.unicodeSelectionSpan(0, i).?;
        try std.testing.expectEqual(@as(usize, 0), selected.start);
        try std.testing.expectEqualStrings("a\u{0300}", label[selected.start..selected.end]);
    }
    try std.testing.expectEqual(null, frame.unicodeSelectionSpan(0, 3));
    try std.testing.expectEqual(@as(u32, 5 * layout.subpixels_per_px), frame.glyphX64(0, 3) - frame.glyphX64(0, 0));
    try std.testing.expectEqual(@as(usize, original.len), frame.lines[0].byte_end);
}

test "nested leading struts keep positive and negative maxima until the real outer cursor" {
    const css = "<!doctype html><style>body{margin:0;padding-top:1px}" ++
        "header{height:10px;margin-bottom:25px;background:red}main{margin-top:10px;background:cyan}" ++
        "section{margin-top:30px;background:blue}article{margin-top:40px;height:10px;background:green}" ++
        "footer{height:10px;background:black}</style>";
    const markup = "<header></header><main><section><article></article></section></main><footer></footer>";
    const cases = [_]struct { extra: []const u8, want: [5]u32 }{
        .{ .extra = "", .want = .{ 1, 51, 51, 51, 61 } },
        .{ .extra = "<style>section{margin-top:-20px}</style>", .want = .{ 1, 31, 31, 31, 41 } },
        .{ .extra = "<style>section{margin-top:-40px}</style>", .want = .{ 1, 11, 11, 11, 21 } },
        .{ .extra = "<style>main{border-top:2px solid black}</style>", .want = .{ 1, 36, 78, 78, 88 } },
    };
    var frame: Frame = .{};
    for (cases) |case| {
        const doc = try std.mem.concat(a, u8, &.{ css, case.extra, markup });
        defer a.free(doc);
        try buildWithPreferences(a, doc, body_fixture_options, body_fixture_preferences, null, null, &frame);
        try std.testing.expectEqual(@as(usize, 5), frame.result.boxes_written);
        for (frame.boxes[0..5], case.want) |box, y| try std.testing.expectEqual(y, box.geometry.rect.y);
    }
}

test "negative nested sibling margins cancel before enforcing the local cursor bound" {
    const css = "<!doctype html><style>body{margin:0}#a{width:40px;height:20px;margin-bottom:40px;background:blue}" ++
        "#b{width:40px;height:20px;margin-top:-40px;background:orange}</style>";
    const markup = "<div><div id=a></div><div id=b></div></div>";
    var frame: Frame = .{};
    try buildWithPreferences(a, css ++ markup, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[1].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[2].geometry.rect.y);
    try buildWithPreferences(a, css ++ "<style>#b{margin-top:-41px}</style>" ++ markup, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 19), frame.boxes[2].geometry.rect.y);
    try std.testing.expectError(error.UnsupportedNestedFlow, buildWithPreferences(
        a,
        css ++ "<style>#b{margin-top:-41px;background:rgb(255 165 0 / .5)}</style>" ++ markup,
        body_fixture_options,
        body_fixture_preferences,
        null,
        null,
        &frame,
    ));
    try std.testing.expectError(error.InputLimit, buildWithPreferences(
        a,
        css ++ "<style>#b{margin-top:-61px}</style>" ++ markup,
        body_fixture_options,
        body_fixture_preferences,
        null,
        null,
        &frame,
    ));
    try std.testing.expectEqual(@as(u32, 19), frame.boxes[2].geometry.rect.y);
}

test "overlap retains the in-flow cursor and separately tracks the earlier leaf paint reach" {
    const source = "<!doctype html><style>body{margin:0}" ++
        "#a{width:40px;height:42px;background:red}" ++
        "#b{width:40px;height:10px;margin-top:-20px;background:green}" ++
        "footer{height:5px;background:blue}</style>" ++
        "<main><div id=a></div><div id=b></div></main><footer></footer>";
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 32), frame.boxes[0].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 22), frame.boxes[2].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 32), frame.boxes[3].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 42), frame.result.document_height);
}

test "visible text overflow retains lines without moving the normal-flow cursor" {
    const head = "<!doctype html><style>body{margin:0;font-family:'Owned Fixture';font-weight:700;font-size:12px}" ++
        "main{width:25px;height:0;line-height:16px;background:red}";
    const leaf = "</style><main>ZZZZ ZZZZ ZZZZ</main>";
    var frame: Frame = .{};
    var prefs = body_fixture_preferences;
    prefs.text_metrics = test_metrics_provider;
    var options = body_fixture_options;
    options.height = 20;
    options.scroll_y = 17;
    try buildWithPreferences(a, head ++ leaf, options, prefs, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 0), frame.body_geometry.?.height);
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[0].geometry.rect.height);
    try std.testing.expectEqual(@as(?layout.Rect, null), frame.boxes[0].geometry.visible);
    try std.testing.expect(frame.boxes[0].geometry.visible_text_overflow);
    try std.testing.expect(!frame.boxes[0].geometry.actionable);
    try std.testing.expectEqual(@as(usize, 3), frame.result.lines_written);
    try std.testing.expectEqual(@as(u32, 48), frame.result.document_height);
    try std.testing.expectEqual(@as(?u32, 48 * layout.subpixels_per_px), frame.result.visible_child_overflow_end_64);
    const previous = frame.result;
    try std.testing.expectError(error.InvalidMetrics, buildWithPreferences(a, head ++ leaf ++ "<div style='height:16px;background:blue'></div>", options, prefs, null, null, &frame));
    try std.testing.expectEqualDeep(previous, frame.result);
    try std.testing.expectError(error.UnsupportedFloatBfcClipping, buildWithPreferences(a, head ++ "main{overflow:hidden}" ++ leaf, options, prefs, null, null, &frame));
    try std.testing.expectEqualDeep(previous, frame.result);
}

test "binding positive max-height stops the trailing margin but preserves child visual overflow" {
    const css = "<!doctype html><style>body{margin:0}main{width:100px;background:green}" ++
        "div{height:51px;width:100px;background:green;margin-bottom:10px}" ++
        "footer{height:5px;width:100px;background:green;margin-top:3px}</style>";
    var frame: Frame = .{};
    var opts = body_fixture_options;
    opts.height = 30;
    for ([_]struct { max: []const u8, height: u32, next_y: u32, body_height: u32, scroll: u32 }{
        .{ .max = "1px", .height = 1, .next_y = 4, .body_height = 9, .scroll = 51 },
        .{ .max = "50px", .height = 50, .next_y = 53, .body_height = 58, .scroll = 58 },
        .{ .max = "51px", .height = 51, .next_y = 61, .body_height = 66, .scroll = 66 },
        .{ .max = "70px", .height = 51, .next_y = 61, .body_height = 66, .scroll = 66 },
    }) |example| {
        const markup = try std.mem.concat(a, u8, &.{ css, "<main style='max-height:", example.max, "'><div></div></main><footer></footer>" });
        defer a.free(markup);
        try buildWithPreferences(a, markup, opts, body_fixture_preferences, null, null, &frame);
        try std.testing.expectEqual(example.height, frame.boxes[0].geometry.rect.height);
        try std.testing.expectEqual(@as(u32, 51), frame.boxes[1].geometry.rect.height);
        try std.testing.expectEqual(example.next_y, frame.boxes[2].geometry.rect.y);
        try std.testing.expectEqual(example.body_height, frame.body_geometry.?.height);
        try std.testing.expectEqual(example.scroll, frame.result.document_height);
    }
}

test "fractional preferred heights preserve exact integer used clamps without rounding" {
    const head = "<!doctype html><style>body{margin:0}section{width:50px;background:green}</style>";
    var frame: Frame = .{};
    for ([_]struct { css: []const u8, height: u32 }{
        .{ .css = "height:40.5px;max-height:30px", .height = 30 },
        .{ .css = "height:5.25px;min-height:18px;box-sizing:border-box;padding:2px", .height = 18 },
        .{ .css = "height:50.25px;min-height:25px;max-height:10px", .height = 25 },
        .{ .css = "height:1cm;max-height:0", .height = 0 },
    }) |example| {
        const markup = try std.mem.concat(a, u8, &.{ head, "<section style='", example.css, "'></section>" });
        defer a.free(markup);
        try buildWithPreferences(a, markup, body_fixture_options, body_fixture_preferences, null, null, &frame);
        try std.testing.expectEqual(example.height, frame.boxes[0].geometry.rect.height);
    }
    const before = frame.result;
    for ([_][]const u8{
        "<section style='height:40.5px;max-height:50px'></section>",
        "<section style='height:40.5px;max-height:10%'></section>",
        "<section style='height:40.5px;max-height:30px;position:absolute'></section>",
    }) |markup| {
        const input = try std.mem.concat(a, u8, &.{ head, markup });
        defer a.free(input);
        try std.testing.expectError(error.UnsupportedFractionalGeometry, buildWithPreferences(a, input, body_fixture_options, body_fixture_preferences, null, null, &frame));
        try std.testing.expectEqualDeep(before, frame.result);
    }
}

test "percentage padding uses each containing inline width across both axes" {
    const page = "<!doctype html><style>body{margin:0;padding:0 10%}" ++
        "main{width:100px;padding:12.5% 10px 5% 10%;background:green}" ++
        "article{width:20px;height:10px;padding:10% 5%;background:blue}</style>" ++
        "<main><article></article></main>";
    var options = body_fixture_options;
    options.width = 200;
    var frame: Frame = .{};
    try buildWithPreferences(a, page, options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(layout.Rect{ .x = 20, .y = 0, .width = 126, .height = 58 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(layout.Rect{ .x = 36, .y = 20, .width = 30, .height = 30 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqual(layout.Insets{ .top = 20, .right = 10, .bottom = 8, .left = 16 }, frame.boxes[0].used_padding);
    try std.testing.expectEqual(layout.Insets{ .top = 10, .right = 5, .bottom = 10, .left = 5 }, frame.boxes[1].used_padding);
    const previous = frame.result;
    const fractional = "<!doctype html><style>body{margin:0}section{padding-top:1.3%;height:10px}</style><section></section>";
    try std.testing.expectError(error.UnsupportedFractionalPadding, buildWithPreferences(a, fractional, options, body_fixture_preferences, null, null, &frame));
    try std.testing.expectEqualDeep(previous, frame.result);
}

test "definite stretch margins fill ordinary and positioned used boxes" {
    var frame: Frame = .{};
    const flow = "<!doctype html><style>body{margin:0}.p{width:100px;height:60px}.c{display:block;min-width:stretch;width:20px;min-height:stretch;margin:0 5px 15px;padding-left:7px;background:green}</style>" ++
        "<div class=p><div class=c></div></div>";
    try buildWithPreferences(a, flow, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 90), frame.boxes[1].geometry.rect.width);
    try std.testing.expectEqual(@as(u32, 60), frame.boxes[1].geometry.rect.height);
    const absolute = "<!doctype html><style>body{margin:0}.p{position:relative;width:100px;height:60px}" ++
        ".c{position:absolute;left:10px;right:20px;bottom:10px;width:stretch;height:stretch;background:green}</style>" ++
        "<div class=p> \n<div class=c></div> \n</div>";
    try buildWithPreferences(a, absolute, body_fixture_options, body_fixture_preferences, null, null, &frame);
    try std.testing.expectEqual(@as(u32, 70), frame.boxes[1].geometry.rect.width);
    try std.testing.expectEqual(@as(u32, 50), frame.boxes[1].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 10), frame.boxes[1].geometry.rect.x);
}

test "fixed first paint projects literal overscroll boundaries but keeps other syntax" {
    var literal = "overscroll-behavior:contain none !important;color:red;overscroll-behavior-y:auto".*;
    try std.testing.expectEqual(@as(usize, 2), try projectFixedScrollBody(&literal));
    try std.testing.expect(std.mem.indexOf(u8, &literal, "color:red") != null);
    var bad = "overscroll-behavior-inline:contain auto".*;
    try std.testing.expectError(error.UnsupportedScrollBehaviorValue, projectFixedScrollBody(&bad));
    var unresolved = "overscroll-behavior:var(--os)".*;
    try std.testing.expectError(error.UnsupportedScrollBehaviorValue, projectFixedScrollBody(&unresolved));
}

test "limited static document scopes retain the live hosts and isolate template fragment rows" {
    const source = "<!doctype html><html><head><noscript data-n-css=''></noscript>" ++
        "<style>template:empty + p{color:red} template .inside + p{color:blue}</style></head>" ++
        "<body><template id='fragment'><div class=inside><button>Inert</button>" ++
        "<svg><path d='M0 0' /></svg></div></template><p>Live</p></body></html>";
    const doc = try dom.parse(std.testing.allocator, source, .{});
    defer doc.deinit(std.testing.allocator);
    var trace: Certification = .{};
    const projected = (try isolateDocumentScopes(std.testing.allocator, source, doc, false, &trace)).?;
    defer projected.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 8), projected.nodes.len);
    try std.testing.expectEqualStrings("template", projected.nodes[5].value);
    try std.testing.expectEqualStrings("p", projected.nodes[6].value);
    try std.testing.expectEqual(projected.nodes[5].parent, projected.nodes[6].parent);
    var frame: Frame = .{};
    try buildWithCertificate(std.testing.allocator, source, test_options, .no_preference, null, &trace, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.boxes_written);
    try std.testing.expectEqualStrings("Live", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expectEqual(cascade.Color{ .r = 255, .g = 0, .b = 0 }, frame.boxes[0].color.?);
    try std.testing.expect(!frame.boxes[0].geometry.actionable);
}

test "strict document scope refuses declarative, active, and visually overridden hosts atomically" {
    const spans = [_][]const u8{
        "<template SHADOWROOTMODE='open'><span>Shadow</span></template>",
        "<template shadowroot='open'><span>Shadow</span></template>",
        "<template data-shadowroot='just data' shadowrootclonable><span>Shadow</span></template>",
        "<template><link rel=stylesheet href=/forbidden.css></template>",
        "<template><style>p{color:blue}</style></template>",
        "<template><template>Nested</template></template>",
        "<template><iframe src='/never'></iframe></template>",
        "<template><script>forbidden()</script></template>",
        "<svg><template>Foreign template</template></svg>",
        "<table><template>Different insertion mode</template></table>",
        "<noscript><p>Real fallback</p></noscript>",
        "<object data='/never'></object>",
        "<embed src='/never'>",
        "<iframe src='/never'></iframe>",
        "<template style='display:block'></template>",
        "<style>template{display:block}</style><template>Visible host</template>",
    };
    var frame: Frame = .{};
    try build(std.testing.allocator, "<p>Baseline</p>", test_options, &frame);
    const before = frame.result;
    for (spans) |candidate| {
        var buffer: [512]u8 = undefined;
        const source = try std.fmt.bufPrint(&buffer, "<!doctype html><html><head></head><body>{s}<p>Live</p></body></html>", .{candidate});
        var trace: Certification = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithCertificate(std.testing.allocator, source, test_options, .no_preference, null, &trace, &frame));
        try std.testing.expectEqualStrings("DocumentScopeUnproven", trace.blocked.?.reason);
        try std.testing.expectEqualDeep(before, frame.result);
    }

    var trace: Certification = .{};
    const head_fallback = "<!doctype html><html><head><noscript><link href=/forbidden.css rel=stylesheet></noscript></head><body><p>Live</p></body></html>";
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithCertificate(std.testing.allocator, head_fallback, test_options, .no_preference, null, &trace, &frame));
    try std.testing.expectEqualStrings("DocumentScopeUnproven", trace.blocked.?.reason);
    try std.testing.expectEqualDeep(before, frame.result);
}

test "certified linked byte budget is per document and retains late reachable winners" {
    const Link = struct {
        first: []const u8,
        second: []const u8,
        budget: [2]usize = undefined,
        calls: usize = 0,

        fn load(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (self.calls == self.budget.len) return error.UnexpectedTestRequest;
            self.budget[self.calls] = remaining;
            self.calls += 1;
            if (std.mem.eql(u8, href, "early.css")) return self.first;
            if (std.mem.eql(u8, href, "late.css")) return self.second;
            return error.UnexpectedTestRequest;
        }
    };
    const inline_bytes = "p{color:black}";
    const html = "<!doctype html><style>" ++ inline_bytes ++ "</style>" ++
        "<link rel=stylesheet href=early.css><link rel=stylesheet href=late.css><p>New</p>";
    const early_rule = "p{color:red}/*";
    const early_suffix = "*/p{color:blue}";
    const late_rule = "p{color:green}";
    const first = try a.alloc(u8, 640 * 1024);
    defer a.free(first);
    @memcpy(first[0..early_rule.len], early_rule);
    @memset(first[early_rule.len .. first.len - early_suffix.len], 'x');
    @memcpy(first[first.len - early_suffix.len ..], early_suffix);
    var data: Link = .{ .first = first, .second = late_rule };
    const loader: StylesheetLoader = .{ .ctx = &data, .load = Link.load };

    var frame: Frame = .{};
    try build(a, "<p>Existing</p>", test_options, &frame);
    try std.testing.expectError(error.StylesheetLimit, buildWithStyles(a, html, test_options, loader, &frame));
    try std.testing.expectEqual(@as(usize, 1), data.calls);
    try std.testing.expectEqual(stylesheet_byte_limit - inline_bytes.len, data.budget[0]);
    try std.testing.expectEqualStrings("Existing", frame.labels[0..frame.used]);

    data.calls = 0;
    var receipt: Certification = .{};
    try buildWithCertificate(a, html, test_options, .no_preference, loader, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 2), data.calls);
    try std.testing.expectEqual(certified_stylesheet_byte_limit - inline_bytes.len, data.budget[0]);
    try std.testing.expectEqual(certified_stylesheet_byte_limit - inline_bytes.len - first.len, data.budget[1]);
    try std.testing.expectEqual(@as(usize, 4), receipt.rules_examined);
    try std.testing.expectEqual(@as(usize, 4), receipt.rules_admitted);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].color.?);
    try std.testing.expectEqualStrings("New", frame.labels[0..frame.used]);

    const oversized_aggregate = try a.alloc(u8, data.budget[1] + 1);
    defer a.free(oversized_aggregate);
    @memset(oversized_aggregate, ' ');
    data.second = oversized_aggregate;
    data.calls = 0;
    receipt = .{};
    try std.testing.expectError(error.StylesheetLimit, buildWithCertificate(a, html, test_options, .no_preference, loader, &receipt, &frame));
    try std.testing.expectEqual(@as(usize, 2), data.calls);
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_admitted);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].color.?);
    try std.testing.expectEqualStrings("New", frame.labels[0..frame.used]);
}

test "cursor certification preserves declarations in a pointer-absent first frame" {
    const source = "cursor: pointer !important;background:green".*;
    try std.testing.expectEqual(@as(usize, 1), try certifyStaticCursorBody(&source));
    try std.testing.expectEqualStrings("cursor: pointer !important;background:green", &source);
    const unsafe = "cursor:url(/cursor.cur), pointer".*;
    try std.testing.expectError(error.UnsupportedStaticCursorValue, certifyStaticCursorBody(&unsafe));
    const html = "<!doctype html><style>main{display:block;width:40px;cursor:pointer;cursor:<value>}</style><main>Page</main>";
    var trace: Certification = .{};
    var frame: Frame = .{};
    const fixed: Preferences = .{ .scroll_behavior = .static_fixed_offset };
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, html, test_options, fixed, null, &trace, &frame));
    trace = .{};
    const outside: Preferences = .{ .scroll_behavior = .static_fixed_offset, .initial_pointer_outside = true };
    try buildWithPreferences(a, html, test_options, outside, null, &trace, &frame);
    try std.testing.expectEqual(@as(usize, 1), trace.static_cursor_declarations);
    try std.testing.expectEqual(@as(?cascade.CursorKeyword, .pointer), frame.boxes[0].cursor);
}

test "ASCII text transform preserves normalized spans, layout and authored input" {
    var visual: Frame = .{};
    var literal: Frame = .{};
    var source = "<style>button{text-transform:uppercase}span{text-transform:none} b{text-transform:lowercase}</style><button> aB &amp; <span>cD</span> <b>EF</b> Gh </button>".*;
    const authored = source;
    try build(a, &source, test_options, &visual);
    try build(a, "<style>button{text-transform:none}</style><button> AB &amp; <span>cD</span> <b>ef</b> GH </button>", test_options, &literal);
    try std.testing.expectEqualSlices(u8, &authored, &source);
    const box = visual.boxes[0];
    try std.testing.expectEqualStrings("AB & cD ef GH", visual.label(box.geometry.id).?);
    try std.testing.expectEqual(literal.boxes[0].geometry, box.geometry);
    try std.testing.expectEqual(literal.lines[0], visual.lines[0]);
    try std.testing.expectEqual(box.geometry.id, visual.hit(8, 8).?);
}

test "unsupported contextual or multi-byte case mapping fails atomically" {
    var frame: Frame = .{};
    try build(a, "<button>Preserved</button>", test_options, &frame);
    try std.testing.expectError(error.UnsupportedUnicodeTextTransform, build(a, "<button style='text-transform:uppercase' lang='tr-TR'><span>i</span></button>", test_options, &frame));
    try std.testing.expectEqualStrings("Preserved", frame.label(frame.boxes[0].geometry.id).?);
    try std.testing.expectError(error.UnsupportedUnicodeTextTransform, build(a, "<button style='text-transform:lowercase' lang='az-Latn'><span>I</span></button>", test_options, &frame));
    try std.testing.expectError(error.UnsupportedUnicodeTextTransform, build(a, "<button style='text-transform:uppercase'>é</button>", test_options, &frame));
    try build(a, "<button style='text-transform:uppercase' lang='tr-TR'><span lang='en'>i</span></button>", test_options, &frame);
    try std.testing.expectEqualStrings("I", frame.label(frame.boxes[0].geometry.id).?);
}

test "certified scripts-off block fallback retains actual child text in the body frame" {
    const source = "<!doctype html><html><head><style>body{margin:0;font-family:'Owned Fixture';font-weight:700;font-size:12px}noscript{display:block;width:250px}" ++
        "noscript p{display:block;margin:0;color:#123456;line-height:20px}</style></head>" ++
        "<body><noscript><p>Enable JavaScript to use the map.</p><p>The text remains visible.</p></noscript></body></html>";
    var frame: Frame = .{};
    var trace: Certification = .{};
    const opts: layout.Options = .{ .width = 1280, .height = 800, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture, .text_metrics = test_metrics_provider };
    try buildWithPreferences(std.testing.allocator, source, opts, prefs, null, &trace, &frame);
    try std.testing.expectEqualStrings("Enable JavaScript to use the map.", frame.label(frame.boxes[1].geometry.id).?);
    try std.testing.expectEqualStrings("The text remains visible.", frame.label(frame.boxes[2].geometry.id).?);
    try std.testing.expect(!frame.boxes[1].geometry.actionable and !frame.boxes[2].geometry.actionable);
}

test "certified scripts-off scope rejects unproved resources and malformed or inline fallback atomically" {
    const cases = [_]struct { head: []const u8, body: []const u8, reason: []const u8 }{
        .{ .head = "", .body = "<noscript><p>Visible fallback</p></noscript>", .reason = "NoscriptFallbackDisplayUnproven" },
        .{ .head = "<style>noscript{display:block}</style>", .body = "<div><noscript><p>Visible fallback</p></noscript></div>", .reason = "NoscriptFallbackDisplayUnproven" },
        .{ .head = "<style>noscript{display:block}</style>", .body = "<noscript><p><div>Unbalanced tree construction</div></p></noscript>", .reason = "NoscriptFallbackMarkupUnproven" },
        .{ .head = "<style>noscript{display:block}</style>", .body = "<noscript><p onclick='x()'>Visible</p></noscript>", .reason = "NoscriptFallbackMarkupUnproven" },
        .{ .head = "<style>noscript{display:block}</style>", .body = "<noscript><p><img src='https://example.invalid/x'></p></noscript>", .reason = "NoscriptFallbackResourceUnproven" },
        .{ .head = "<style>noscript{display:block}</style>", .body = "<noscript><iframe src='/never'></iframe></noscript>", .reason = "NoscriptFallbackResourceUnproven" },
    };
    var frame: Frame = .{};
    try build(std.testing.allocator, "<p>Baseline</p>", test_options, &frame);
    const before = frame.result;
    const opts: layout.Options = .{ .width = 1280, .height = 800, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture };
    for (cases) |case| {
        var buf: [512]u8 = undefined;
        const source = try std.fmt.bufPrint(&buf, "<!doctype html><html><head>{s}</head><body>{s}</body></html>", .{ case.head, case.body });
        var trace: Certification = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(std.testing.allocator, source, opts, prefs, null, &trace, &frame));
        try std.testing.expectEqualStrings(case.reason, trace.blocked.?.reason);
        try std.testing.expectEqualDeep(before, frame.result);
    }
}

test "paint projection refuses real support declarations, never same-sheet text" {
    var frame: Frame = .{};
    const prefs: Preferences = .{ .scroll_behavior = .static_fixed_offset, .initial_pointer_outside = true };
    const css = "<!doctype html><style>/* cursor @supports and scroll-behavior */ p{cursor:pointer;scroll-behavior:smooth;--quoted:'cursor:wait; @supports (scroll-behavior: smooth)';background:red} @supports (/* cursor:wait */ display/**/:/* scroll-behavior:smooth */block){p{background:green}}</style><p>Yes</p>";
    var receipt: Certification = .{};
    try buildWithPreferences(a, css, test_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].background_color.?);
    try std.testing.expectEqual(@as(usize, 1), receipt.fixed_scroll_declarations);
    try std.testing.expectEqual(@as(usize, 1), receipt.static_cursor_declarations);

    const before = frame.boxes[0].geometry.id;
    const real_queries = .{
        .{ "@supports not (/* note */ CuRsOr /**/:pointer){p{color:red}}", error.UnsupportedStaticCursorFeatureQuery },
        .{ "@supports ((display:block) and (SCROLL-behavior:smooth)){p{color:red}}", error.UnsupportedScrollBehaviorFeatureQuery },
        .{ "@media screen{@supports (overscroll-behavior-inline:contain){p{color:red}}}", error.UnsupportedScrollBehaviorFeatureQuery },
        .{ "@supports (overscroll-behavior-block:contain){p{color:red}}", error.UnsupportedScrollBehaviorFeatureQuery },
        .{ "@supports not (\\63 ursor:pointer){p{color:red}}", error.UncertifiedStylesheet },
    };
    inline for (real_queries) |case| {
        try std.testing.expectError(case[1], buildWithPreferences(a, "<!doctype html><style>" ++ case[0] ++ "</style><p>No</p>", test_options, prefs, null, &receipt, &frame));
        try std.testing.expectEqualStrings("Yes", frame.label(before).?);
    }
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, "<!doctype html><style>@supports not selector(:unknown-proof){p{color:red}}</style><p>No</p>", test_options, prefs, null, &receipt, &frame));
}

test "certified author layers preserve normal and reversed important precedence before specificity" {
    var frame: Frame = .{};
    var trace: Certification = .{};
    const red: cascade.Color = .{ .r = 255, .g = 0, .b = 0 };
    const green: cascade.Color = .{ .r = 0, .g = 128, .b = 0 };
    const blue: cascade.Color = .{ .r = 0, .g = 0, .b = 255 };
    const ordinary =
        "<!doctype html><style>@layer early,late;" ++
        "@layer late{p{color:green}}" ++
        "@layer early{#target{color:red}}</style><p id=target>Layered</p>";
    try buildWithCertificate(a, ordinary, test_options, .no_preference, null, &trace, &frame);
    try std.testing.expectEqual(green, frame.boxes[0].color.?);
    const first_hash = trace.source_sha256;
    trace = .{};
    const reversed =
        "<!doctype html><style>@layer late,early;" ++
        "@layer late{p{color:green}}" ++
        "@layer early{#target{color:red}}</style><p id=target>Layered</p>";
    try buildWithCertificate(a, reversed, test_options, .no_preference, null, &trace, &frame);
    try std.testing.expectEqual(red, frame.boxes[0].color.?);
    try std.testing.expect(!std.mem.eql(u8, &first_hash, &trace.source_sha256));
    trace = .{};
    const important =
        "<!doctype html><style>@layer early,late;" ++
        "#target{color:red!important}" ++
        "@layer late{#target{color:red!important}}" ++
        "@layer early{p{color:green!important}}</style><p id=target style='color:blue'>Layered</p>";
    try buildWithCertificate(a, important, test_options, .no_preference, null, &trace, &frame);
    try std.testing.expectEqual(green, frame.boxes[0].color.?);
    trace = .{};
    const inline_style =
        "<!doctype html><style>@layer early{p{color:green!important}}" ++
        "</style><p style='color:blue!important'>Layered</p>";
    try buildWithCertificate(a, inline_style, test_options, .no_preference, null, &trace, &frame);
    try std.testing.expectEqual(blue, frame.boxes[0].color.?);
    trace = .{};
    const nested =
        "<!doctype html><style>@layer a, b;" ++
        "@layer a.nested{#target{color:red}}" ++
        "@layer a{p{color:blue}}" ++
        "@media(min-width:120px){@layer b{@supports(color:green){p{color:green}}}}" ++
        "</style><p id=target>Layered</p>";
    try buildWithCertificate(a, nested, test_options, .no_preference, null, &trace, &frame);
    try std.testing.expectEqual(green, frame.boxes[0].color.?);
    trace = .{};
    var narrow = test_options;
    narrow.width = 100;
    try buildWithCertificate(a, nested, narrow, .no_preference, null, &trace, &frame);
    try std.testing.expectEqual(blue, frame.boxes[0].color.?);
    trace = .{};
    const unsupported =
        "<!doctype html><style>@layer a{p{color:red}}" ++
        "p{color:revert-layer}</style><p>Must not commit</p>";
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithCertificate(a, unsupported, test_options, .no_preference, null, &trace, &frame));
    try std.testing.expectEqualStrings("LayerRollbackUnproven", trace.blocked.?.reason);
    try std.testing.expectEqualStrings("Layered", frame.labels[0..frame.used]);
    try std.testing.expectEqual(blue, frame.boxes[0].color.?);
}

test "explicit expanded capture only extends the aggregate and publishes atomically" {
    const Fixture = struct {
        sheets: [2][]const u8,
        calls: usize = 0,
        budgets: [2]usize = undefined,

        fn load(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            const index: usize = if (std.mem.eql(u8, href, "first.css"))
                0
            else if (std.mem.eql(u8, href, "second.css"))
                1
            else
                return error.UnexpectedTestRequest;
            if (self.calls != index) return error.UnexpectedTestRequest;
            self.calls += 1;
            self.budgets[index] = remaining;
            return self.sheets[index];
        }
    };
    const source = "<!doctype html><link rel=stylesheet href=first.css><link rel=stylesheet href=second.css><p>Expanded</p>";
    const first = try a.alloc(u8, 700000);
    defer a.free(first);
    @memset(first, ' ');
    @memcpy(first[0.."p{color:red}".len], "p{color:red}");
    const second = try a.alloc(u8, expanded_capture_css_byte_limit - first.len + 1);
    defer a.free(second);
    @memset(second, ' ');
    @memcpy(second[0.."p{color:green}".len], "p{color:green}");
    var fixture: Fixture = .{ .sheets = .{ first, second[0 .. second.len - 1] } };
    const loader: StylesheetLoader = .{ .ctx = &fixture, .load = Fixture.load };

    var frame: Frame = .{};
    try build(a, "<p>Before</p>", test_options, &frame);
    const before = frame.result;
    var receipt: Certification = .{};
    try std.testing.expectError(error.UnsupportedStylesheetPolicy, buildWithPreferences(a, source, test_options, .{ .expanded_capture_css_budget = true }, loader, &receipt, &frame));
    try std.testing.expectEqual(@as(usize, 0), fixture.calls);
    try std.testing.expectEqualDeep(before, frame.result);

    const prefs: Preferences = .{ .capture_sheet_budget = true, .expanded_capture_css_budget = true };
    try buildWithPreferences(a, source, test_options, prefs, loader, &receipt, &frame);
    try std.testing.expectEqualSlices(usize, &.{ certified_stylesheet_byte_limit, expanded_capture_css_byte_limit - first.len }, &fixture.budgets);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].color.?);
    const committed = frame.result;

    fixture.calls = 0;
    fixture.sheets[1] = second;
    try std.testing.expectError(error.StylesheetLimit, buildWithPreferences(a, source, test_options, prefs, loader, &receipt, &frame));
    try std.testing.expectEqualDeep(committed, frame.result);

    fixture.calls = 0;
    fixture.sheets[1] = second[0 .. second.len - 1];
    var failing = std.testing.FailingAllocator.init(a, .{ .fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, buildWithPreferences(failing.allocator(), source, test_options, prefs, loader, &receipt, &frame));
    try std.testing.expectEqual(@as(usize, 0), fixture.calls);
    try std.testing.expectEqualDeep(committed, frame.result);
}

test "certified supports separates absent proprietary aliases from unknown grammar" {
    const Feature = viewport_media.FeatureState;
    for ([_][]const u8{
        "-webkit-hyphens: none",
        "-WEBKIT-HYPHENS: auto",
        "-webkit-hyphens: inherit",
        "-webkit-hyphens: var(--dynamic)",
        "-moz-orient: horizontal",
        "-MOZ-ORIENT: block",
        "-moz-orient: inline !important",
        "-moz-orient: var(--dynamic)",
    }) |decl| try std.testing.expectEqual(Feature.rejected, certifiedDeclarationSupport(decl));
    for ([_][]const u8{
        "-webkit-text-size-adjust: 100%",
        "-future-hyphens: auto",
    }) |decl| try std.testing.expectEqual(Feature.unproven, certifiedDeclarationSupport(decl));
    try std.testing.expectEqual(Feature.supported, certifiedDeclarationSupport("--moz-orient: horizontal"));

    // Compound decisions use normal logic, not content matching or an
    // assumption about the unknown declaration on the opposite side.
    var out: [512]u8 = undefined;
    const base = "p{color:green}";
    const off = "@supports ((-webkit-hyphens: auto) and (-future-hyphens: auto)) or ((-MOZ-ORIENT: vertical) and (color: rgb(from blue b g r))){p{color:red}}";
    const n = try viewport_media.flattenCertified(base ++ off, 800, 600, &out, certifiedDeclarationSupport, .no_preference, .light);
    try std.testing.expectEqualStrings(base, out[0..n]);
    const on = "@supports not ((-moz-orient: inline) and (-future-hyphens: auto)){p{color:green}}";
    const m = try viewport_media.flattenCertified(on, 800, 600, &out, certifiedDeclarationSupport, .no_preference, .light);
    try std.testing.expectEqualStrings(base, out[0..m]);
    try std.testing.expectError(error.FeatureQueryUnproven, viewport_media.flattenCertified("@supports (-moz-orient: inline) or (-future-hyphens: auto){p{color:red}}", 800, 600, &out, certifiedDeclarationSupport, .no_preference, .light));
}

test "packed layer marks do not expand proof or publish a partial frame" {
    var frame: Frame = .{};
    try build(a, "<p>Committed</p>", test_options, &frame);
    const before = frame.result;
    const css_rule = ".absent{color:red}";
    const prefix = "@layer abundant{";
    const suffix = "}";
    const size = prefix.len + css_rule.len * (author_layers.max_proof_rules + 64) + suffix.len;
    const source = try a.alloc(u8, size);
    defer a.free(source);
    @memcpy(source[0..prefix.len], prefix);
    for (0..author_layers.max_proof_rules + 64) |i| {
        const start = prefix.len + i * css_rule.len;
        @memcpy(source[start .. start + css_rule.len], css_rule);
    }
    @memcpy(source[source.len - suffix.len ..], suffix);
    var receipt: Certification = .{};
    const Fixture = struct {
        body: []const u8,

        fn load(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (!std.mem.eql(u8, href, "abundant.css") or self.body.len > remaining) return error.UnexpectedTestRequest;
            return self.body;
        }
    };
    var fixture: Fixture = .{ .body = source };
    const loader: StylesheetLoader = .{ .ctx = &fixture, .load = Fixture.load };
    const html = "<!doctype html><link rel=stylesheet href=abundant.css><p>Candidate</p>";
    try std.testing.expectError(error.CertificationLimit, buildWithCertificate(a, html, test_options, .no_preference, loader, &receipt, &frame));
    try std.testing.expectEqual(author_layers.max_proof_rules, receipt.rules_examined);
    try std.testing.expectEqualDeep(before, frame.result);
}

const table_shape = @import("static_table_shape.zig");
const auto_table = layout.AutoTable;
const table_unit = layout.subpixels_per_px;
const TableScope = struct {
    indexes: []const NodeInfo,

    fn permit(ctx: *const anyopaque, node: u16, role: table_shape.Role) bool {
        const self: *const TableScope = @ptrCast(@alignCast(ctx));
        const entry = self.indexes[node];
        if (entry.attrs.hidden) return false;
        const element = entry.element orelse return false;
        for (element.attributes) |attr| {
            if (isAny(attr.name, &.{ "id", "class", "style", "lang" })) continue;
            if (dom.eq(attr.name, "dir") and dom.eq(attr.value, "ltr")) continue;
            if (role == .header_cell and dom.eq(attr.name, "scope") and dom.eq(attr.value, "col")) continue;
            return false;
        }
        return true;
    }
};
const TableCaption = struct {
    geometry: auto_table.Caption,
    min_width: u32,
    paint: ?cascade.Color,
    node: u16,
};
const TableText = struct {
    block: layout.Block,
    paint: ?cascade.Color,
    color: ?cascade.Color,
    span: Span,
    edge: BorderEdge,
    shadow: ?@FieldType(cascade.BoxShadow, "inset") = null,
    align_bottom: bool = false,
    shaped: []const PositionedAsciiGlyph = &.{},
    shaped_baseline_64: u32 = 0,
    used_height: u32 = 0,
    single_line_64: u32,
    track_rounding_64: u32 = 0,
    box: layout.Box = undefined,
};

fn groupedControlHit(box: StyledBox, x: u32, y: u32) bool {
    const v = box.geometry.precise orelse layout.VerticalGeometry.fromRect(box.geometry.rect);
    const snapped = v.snapRect(box.geometry.rect.x, box.geometry.rect.width);
    const dx = @as(f64, @floatFromInt(x)) - @as(f64, @floatFromInt(snapped.x));
    const dy = @as(f64, @floatFromInt(y + box.control_group_scroll_y)) - @as(f64, @floatFromInt(snapped.y));
    const w: f64 = @floatFromInt(snapped.width);
    const h: f64 = @floatFromInt(snapped.height);
    if (dx < 0 or dy < 0 or dx >= w or dy >= h) return false;
    const radii = cascade.PaintRadius.resolve(box.radii, w, h) catch return false;
    const corners = [_]struct { f64, f64 }{ .{ dx, dy }, .{ w - dx, dy }, .{ w - dx, h - dy }, .{ dx, h - dy } };
    for (corners, radii) |corner, r| {
        const ix, const iy = corner;
        if (r.x != 0 and r.y != 0 and ix < r.x and iy < r.y) {
            const u = (ix - r.x) / r.x;
            const z = (iy - r.y) / r.y;
            return u * u + z * z <= 1;
        }
    }
    return true;
}

const StaticControlGroup = struct {
    const Member = struct {
        node: u16,
        label: []const u8,
        metrics: layout.TextMetrics,
        positions: []const PositionedAsciiGlyph,
        edges: BorderEdges,
        pads: layout.Insets,
        radii: cascade.PaintRadius.Specified,
        foreground: cascade.Color,
        background: ?cascade.Color,
    };
    owner: usize,
    measured: grouped_controls.Row,
    members: [grouped_controls.max_buttons]Member,

    fn candidate(alloc: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, source: usize, computed: cascade.Computed, provider: TextMetricsProvider) !?StaticControlGroup {
        if (!dom.eq(doc.nodes[source].value, "div")) return null;
        var children: [grouped_controls.max_buttons]u16 = undefined;
        var count: usize = 0;
        for (doc.nodes[source + 1 ..], source + 1..) |node, i| {
            if (!isDescendant(doc, i, source)) break;
            if (node.parent != @as(u16, @intCast(source))) continue;
            if (node.kind == .text) {
                if (dom.trim(node.value).len != 0) return null;
                continue;
            }
            if (!dom.eq(node.value, "button") or count == children.len) return null;
            children[count] = @intCast(i);
            count += 1;
        }
        if (count < 2) return null;
        const host = computed.style;
        if (!rowStyleBase(host) or !noUsedSize(host) or host.display != .inline_flex or
            ((host.position orelse .static) != .static and host.position != .relative) or
            (if (host.z_index) |z| z == .level else false) or
            !isAutoPositionInset(host.top) or !isAutoPositionInset(host.right) or !isAutoPositionInset(host.bottom) or !isAutoPositionInset(host.left) or
            hasPhysicalBorder(host) or hasBackgroundImage(host) or host.clip != null or (host.background_color != null and host.background_color.?.a != 0) or
            (host.overflow_x orelse .visible) != .visible or (host.overflow_y orelse .visible) != .visible or
            !std.meta.eql(try rowPadding(host), layout.Insets{}) or
            (host.flex_direction orelse .row) != .row or (host.flex_wrap orelse .nowrap) != .nowrap or
            (host.justify_content != null and host.justify_content != .normal) or
            (host.align_items != null and host.align_items != .normal and host.align_items != .stretch) or
            host.flexGridColumnGap() != 0 or (host.row_gap orelse 0) != 0)
            return error.UnsupportedControlGroup;
        var members: [grouped_controls.max_buttons]Member = undefined;
        var inputs: [grouped_controls.max_buttons]grouped_controls.Button = undefined;
        var shared: ?cascade.Color = null;
        for (children[0..count], 0..) |child, j| {
            const attrs = indexes[child].element.?;
            if (attrs.disabled or !ordinaryExplicitButton(attrs.attributes)) return error.UnsupportedControlGroup;
            for (attrs.attributes) |attr|
                if (isAny(attr.name, &.{ "aria-labelledby", "aria-label", "role", "tabindex", "contenteditable", "autofocus" }))
                    return error.UnsupportedControlGroup;
            if (child + 1 >= doc.nodes.len or doc.nodes[child + 1].parent != child or doc.nodes[child + 1].kind != .text or
                (child + 2 < doc.nodes.len and doc.nodes[child + 2].parent == child))
                return error.UnsupportedControlGroup;
            const label = dom.trim(doc.nodes[child + 1].value);
            if (label.len == 0 or label.len > 128) return error.UnsupportedControlGroup;
            for (label) |c| if (!std.ascii.isAlphanumeric(c) and c != ' ') return error.UnsupportedControlGroup;
            if (std.mem.indexOf(u8, label, "  ") != null) return error.UnsupportedControlGroup;

            var generated_group: GeneratedBoxes = .{};
            const cs = try compute(sheet, doc, indexes, child, computed, alloc, scratch, shell, &generated_group, null);
            const style = cs.style;
            const color = style.color orelse return error.UnsupportedControlGroup;
            const background = style.background_color orelse return error.UnsupportedControlGroup;
            const edges = resolveBorderEdges(style.borders orelse return error.UnsupportedControlGroup, color);
            const border = edges.left;
            if (border.color == null or border.color.?.a != 255 or border.style != .solid or
                !std.meta.eql(border, edges.top) or !std.meta.eql(border, edges.right) or !std.meta.eql(border, edges.bottom) or
                style.borders.?.style_explicit_mask != 0b1111 or
                (shared != null and !std.meta.eql(shared.?, border.color.?)))
                return error.UnsupportedControlGroup;
            shared = border.color;
            if ((background.a != 0 and background.a != 255) or color.a != 255 or !rowStyleBase(style) or
                !noUsedSize(style) or generated_group.active() or generated_group.first_letter != null or
                hasBackgroundImage(style) or style.clip != null or (style.order orelse 0) != 0 or
                (style.flex_basis != null and style.flex_basis.? != .auto) or
                (style.display != null and style.display != .block and style.display != .inline_block and style.display != .inline_box) or
                ((style.position orelse .static) != .static and style.position != .relative) or
                (if (style.z_index) |z| z == .level else false) or (style.align_self != null and style.align_self != .auto) or
                !isAutoPositionInset(style.top) or !isAutoPositionInset(style.right) or !isAutoPositionInset(style.bottom) or !isAutoPositionInset(style.left) or
                (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
                (style.white_space orelse .normal) != .normal or (style.text_transform orelse .none) != .none or
                (style.outline_style != null and style.outline_style != .none) or
                (style.background_clip orelse .border_box) != .border_box or
                (style.appearance != null and style.appearance != .none and style.appearance != .button and style.appearance != .auto))
                return error.UnsupportedControlGroup;
            if (!cascade.MarginLength.isZero(style.margin_right) or hasVerticalMargin(style)) return error.UnsupportedControlGroup;
            const margin = switch (style.margin_left orelse cascade.MarginLength{ .px = 0 }) {
                .px => |px| px,
                else => return error.UnsupportedControlGroup,
            };
            const size = try stockControlRun(alloc, provider, cs, label);
            const pad = try rowPadding(style);
            // Radius resolution first validates supported value types. A square
            // internal corner is invariant under proportional outer scaling.
            const radii = style.paintRadii();
            const resolved = try cascade.PaintRadius.resolve(radii, 256, 256);
            var typed_radius: grouped_controls.Radii = undefined;
            for (&typed_radius, resolved) |*dest, corner| dest.* = .{
                .x_64 = @intFromFloat(@ceil(corner.x * 64)),
                .y_64 = @intFromFloat(@ceil(corner.y * 64)),
            };
            const line = size.metrics.advanceY();
            const asc = ((size.metrics.face.ascent_64 + 32) / 64) * 64;
            const desc = ((size.metrics.face.descent_64 + 32) / 64) * 64;
            const baseline = @divFloor(@as(i32, @intCast(asc)) + @divFloor(@as(i32, @intCast(line)) - @as(i32, @intCast(asc + desc)), 2), 64) * 64;
            if (baseline < 0 or baseline > line) return error.UnsupportedControlGroup;
            inputs[j] = .{
                .label_width_64 = size.width,
                .line_height_64 = line,
                .label_baseline_64 = @intCast(baseline),
                .padding = .{ .left = pad.left, .right = pad.right, .top = pad.top, .bottom = pad.bottom },
                .border_px = border.width,
                .margin_left_px = margin,
                .radii = typed_radius,
            };
            members[j] = .{
                .node = child,
                .label = label,
                .metrics = size.metrics,
                .positions = size.positions,
                .edges = edges,
                .pads = pad,
                .radii = radii,
                .foreground = color,
                .background = if (background.a != 0) background else null,
            };
        }
        return .{ .owner = 0, .measured = try grouped_controls.measure(inputs[0..count]), .members = members };
    }

    fn publish(self: StaticControlGroup, out: *Frame, marker: layout.Box, opt: layout.Options) !void {
        const mv = marker.precise orelse layout.VerticalGeometry.fromRect(marker.rect);
        const mh = marker.horizontal orelse layout.HorizontalGeometry{
            .x_px64 = marker.rect.x * 64,
            .width_px64 = marker.rect.width * 64,
            .content_px64 = marker.rect.width * 64,
        };
        if (mh.width_px64 != self.measured.width_64 or mv.height_64 != self.measured.height_64 or
            marker.actionable or marker.line_count != 0 or marker.continuations != null)
            return error.UnsupportedControlGroup;
        for (self.measured.items(), self.members[0..self.measured.len]) |child, member| {
            const i = out.result.boxes_written;
            const ln = out.result.lines_written;
            if (i == out.boxes.len or ln == out.lines.len or member.label.len > out.labels.len - out.used)
                return error.InputLimit;
            const source_id = @as(u32, member.node) + 1;
            const v: layout.VerticalGeometry = .{ .y_64 = mv.y_64 + child.y_64, .height_64 = child.height_64 };
            const h: layout.HorizontalGeometry = .{ .x_px64 = mh.x_px64 + child.x_64, .width_px64 = child.width_64, .content_px64 = child.width_64 };
            const rect = h.project(v);
            const live = layout.clipVertical(rect, v.optional(), opt.height, opt.scroll_y);
            // Our one intentional stacking overlap is inside this group.
            // Disallow intersecting unrelated authored action boxes.
            for (out.boxes[0..i], 0..) |other, at| {
                if (other.control_group == marker.id or !intersects(other.geometry.rect, rect)) continue;
                if (other.geometry.actionable or
                    (at > self.owner and other.paint_order >= out.boxes[self.owner].paint_order and
                        (other.background_color != null or other.border_edges != null or other.border_width != 0 or
                            other.geometry.line_count != 0 or other.outline != null or other.exterior_shadow != null)))
                    return error.UnsupportedControlGroup;
            }
            const start = out.used;
            @memcpy(out.labels[start..][0..member.label.len], member.label);
            var pen = mh.x_px64 + child.label_x_64;
            for (member.positions, 0..) |position, j| {
                if (position.draw_pen_65536 / 1024 != pen - mh.x_px64 - child.label_x_64)
                    return error.UnsupportedControlGroupShaping;
                out.glyph_origins_64[start + j] = pen;
                out.glyph_draw_sub64[start + j] = @intCast(position.draw_pen_65536 % 1024);
                pen += position.layout_advance_64;
            }
            const line_v: layout.VerticalGeometry = .{ .y_64 = mv.y_64 + child.label_top_64, .height_64 = member.metrics.advanceY() };
            const x = mh.x_px64 + child.label_x_64;
            out.lines[ln] = .{
                .node_id = source_id,
                .byte_start = 0,
                .byte_end = member.label.len,
                .rect = line_v.toRect(x / 64, layout.ceilPx(pen - x + x % 64)),
                .font = .{
                    .face_id = member.metrics.face.face_id,
                    .font_px = member.metrics.font_px,
                    .baseline_64 = mv.y_64 + child.label_baseline_64,
                    .x_64 = x,
                    .advance_64 = pen - x,
                    .top_64 = line_v.y_64,
                    .line_height_64 = line_v.height_64,
                },
            };
            out.spans[i] = .{ .start = start, .len = member.label.len };
            out.boxes[i] = .{
                .geometry = .{
                    .id = source_id,
                    .rect = rect,
                    .visible = if (live) |clipped| clipped.rect else null,
                    .precise = v.optional(),
                    .horizontal = h,
                    .visible_precise = if (live) |clipped| clipped.precise else null,
                    .actionable = live != null,
                    .first_line = ln,
                    .line_count = 1,
                },
                .source_node = source_id,
                .color = member.foreground,
                .control = false,
                .disabled = false,
                .control_group = marker.id,
                .control_group_scroll_y = opt.scroll_y,
                .background_color = member.background,
                .border_edges = member.edges,
                .radii = member.radii,
                .used_padding = member.pads,
                .intrinsic_overlay = true,
                .paint_order = out.boxes[self.owner].paint_order,
            };
            out.used += member.label.len;
            out.result.boxes_written += 1;
            out.result.lines_written += 1;
        }
    }
};

const CompoundIconControl = struct {
    owner: usize = 0,
    member: StaticControlGroup.Member,
    width_64: u32,
    height_64: u32,
    label_x_64: u32,
    label_y_64: u32,
    label_baseline_64: u32,
    svg_node: u16,
    svg_rect: fixed_row.Rect,
    svg: *const svg_shapes.Picture,
    caret_rect: fixed_row.Rect,
    caret_edges: BorderEdges,

    fn stage(alloc: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, source: usize, cs: cascade.Computed, generated: GeneratedBoxes, provider: TextMetricsProvider) !?CompoundIconControl {
        const style = cs.style;
        const element = indexes[source].element.?;
        const after = generated.after orelse return null;
        if (!ordinaryExplicitButton(element.attributes) or element.disabled or generated.before != null or generated.first_letter != null or
            style.display != .flex or (style.appearance != null and style.appearance != .none and style.appearance != .button and style.appearance != .auto) or style.font_size == null or (style.align_items orelse .normal) != .center or
            (style.flex_direction orelse .row) != .row or (style.flex_wrap orelse .nowrap) != .nowrap or
            (style.justify_content != null and style.justify_content != .normal and style.justify_content != .start) or
            (style.position orelse .static) != .static or (style.order orelse 0) != 0 or (style.flex_grow orelse 0) != 0 or
            (style.flex_basis orelse .auto) != .auto or
            !rowStyleBase(style) or !noUsedSize(style) or !zeroRowMargins(style) or
            (style.text_decoration_line orelse .none) != .none or (style.text_transform orelse .none) != .none or
            ((style.white_space orelse .normal) != .normal and style.white_space != .nowrap) or (style.background_clip orelse .border_box) != .border_box or
            hasBackgroundImage(style) or style.clip != null or style.overflow_x != null or style.overflow_y != null or
            (style.outline_style orelse .none) != .none or (style.z_index != null and style.z_index.? == .level))
            return null;
        for (element.attributes) |attr| if (dom.eq(attr.name, "aria-label")) return null;
        const foreground = style.color orelse return null;
        const background = style.background_color orelse return null;
        if (foreground.a != 255 or (background.a != 255 and background.a != 0)) return null;
        const edge_spec = style.borders orelse return null;
        const edges = resolveBorderEdges(edge_spec, foreground);
        const border = edges.top;
        if (edge_spec.style_explicit_mask != 0b1111 or border.style != .solid or border.color == null or border.color.?.a != 255 or
            !std.meta.eql(border, edges.right) or !std.meta.eql(border, edges.bottom) or !std.meta.eql(border, edges.left)) return null;
        const arrows = resolveBorderEdges(after.borders orelse return null, after.color orelse foreground);
        if (!rowStyleBase(after) or !noUsedSize(after) or (after.position orelse .static) != .static or
            (after.display != .inline_block and after.display != .block) or (after.order orelse 0) != 0 or
            (after.flex_grow orelse 0) != 0 or (after.align_self orelse .auto) != .auto or
            !std.meta.eql(try rowPadding(after), layout.Insets{}) or !cascade.MarginLength.isZero(after.margin_top) or
            !cascade.MarginLength.isZero(after.margin_right) or !cascade.MarginLength.isZero(after.margin_bottom) or
            after.hasCornerPaint() or hasBackgroundImage(after) or (after.background_color != null and after.background_color.?.a != 0) or
            arrows.top.width < 2 or arrows.top.style != .solid or arrows.left.style != .solid or arrows.right.style != .solid or
            arrows.left.width != arrows.top.width or arrows.right.width != arrows.top.width or arrows.bottom.width != 0 or
            (arrows.top.color orelse return null).a != 255 or (if (arrows.left.color) |color| color.a != 0 else false) or
            (if (arrows.right.color) |color| color.a != 0 else false))
            return null;
        var icon: ?usize = null;
        var label: ?[]const u8 = null;
        for (doc.nodes[source + 1 ..], source + 1..) |node, j| {
            if (!isDescendant(doc, j, source)) break;
            if (node.parent != @as(u16, @intCast(source))) continue;
            if (node.kind == .text) {
                const value = dom.trim(node.value);
                if (value.len == 0) continue;
                if (icon == null or label != null or value.len > 128) return null;
                for (value) |c| if (!std.ascii.isAlphanumeric(c) and c != ' ') return null;
                if (std.mem.indexOf(u8, value, "  ") != null) return null;
                label = value;
                continue;
            }
            if (icon != null or !dom.eq(node.value, "svg")) return null;
            icon = j;
        }
        const i = icon orelse return null;
        const text = label orelse return null;
        var icon_generated: GeneratedBoxes = .{};
        const icon_cs = try compute(sheet, doc, indexes, i, cs, alloc, scratch, shell, &icon_generated, null);
        const svg_style = icon_cs.style;
        if (!rowStyleBase(svg_style) or icon_generated.active() or icon_generated.first_letter != null or
            (svg_style.display != null and svg_style.display != .inline_block and svg_style.display != .inline_box and svg_style.display != .block) or
            (svg_style.position orelse .static) != .static or hasPhysicalBorder(svg_style) or svg_style.hasCornerPaint() or
            !zeroRowMargins(svg_style) or !std.meta.eql(try rowPadding(svg_style), layout.Insets{}) or hasBackgroundImage(svg_style) or
            (svg_style.background_color != null and svg_style.background_color.?.a != 0) or
            (svg_style.order orelse 0) != 0 or (svg_style.flex_grow orelse 0) != 0 or (svg_style.flex_basis orelse .auto) != .auto or
            (svg_style.align_self orelse .auto) != .auto or svg_style.min_width != null or svg_style.max_width != null or
            svg_style.min_height != null or svg_style.max_height != null)
            return null;
        const width = svg_style.width orelse return null;
        const height = fixedHeight(svg_style.height) orelse return null;
        if (width != .px or width.px == 0 or width.px > 128 or height == 0 or height > 128) return null;
        const picture = try attachSvgPicture(alloc, doc, indexes, i, svg_style, foreground, sheet);
        const run = try stockControlRun(alloc, provider, cs, text);
        const line = run.metrics.advanceY();
        const asc = ((run.metrics.face.ascent_64 + 32) / 64) * 64;
        const desc = ((run.metrics.face.descent_64 + 32) / 64) * 64;
        const baseline = @divFloor(@as(i32, @intCast(asc)) + @divFloor(@as(i32, @intCast(line)) - @as(i32, @intCast(asc + desc)), 2), 64) * 64;
        if (baseline < 0 or baseline > line) return null;
        const pad = try rowPadding(style);
        const left = (pad.left + border.width) * 64;
        const top = (pad.top + border.width) * 64;
        const gap = style.flexGridColumnGap() * 64;
        const svg_width = width.px * 64;
        const svg_height = height * 64;
        const caret_height = arrows.top.width * 64;
        const caret_margin = try fixedInlineMargin(after.margin_left, true);
        const content_height = @max(line, svg_height, caret_height);
        const text_x = left + svg_width + gap;
        const text_y = top + (content_height - line) / 2;
        const caret_x = text_x + run.width + gap + caret_margin;
        const caret_width = caret_height * 2;
        const total_width = caret_x + caret_width + (pad.right + border.width) * 64;
        const total_height = top + content_height + (pad.bottom + border.width) * 64;
        if (total_width > layout.max_viewport_axis * 64 or total_height > 128 * 64) return null;
        return .{
            .member = .{
                .node = @intCast(source),
                .label = text,
                .metrics = run.metrics,
                .positions = run.positions,
                .edges = edges,
                .pads = pad,
                .radii = style.paintRadii(),
                .foreground = foreground,
                .background = if (background.a == 0) null else background,
            },
            .width_64 = total_width,
            .height_64 = total_height,
            .label_x_64 = text_x,
            .label_y_64 = text_y,
            .label_baseline_64 = text_y + @as(u32, @intCast(baseline)),
            .svg_node = @intCast(i),
            .svg = picture,
            .svg_rect = .{ .x = left, .y = top + (content_height - svg_height) / 2, .width = svg_width, .height = svg_height },
            .caret_rect = .{ .x = caret_x, .y = top + (content_height - caret_height) / 2, .width = caret_width, .height = caret_height },
            .caret_edges = arrows,
        };
    }

    fn publish(self: CompoundIconControl, out: *Frame, marker: layout.Box, opt: layout.Options) !void {
        const h = marker.horizontal orelse layout.HorizontalGeometry{ .x_px64 = marker.rect.x * 64, .width_px64 = marker.rect.width * 64, .content_px64 = marker.rect.width * 64 };
        const v = marker.precise orelse layout.VerticalGeometry.fromRect(marker.rect);
        if (h.width_px64 != self.width_64 or v.height_64 != self.height_64 or marker.continuations != null or marker.line_count != 0 or marker.actionable)
            return error.UnsupportedCompoundButton;
        // The only descendants are non-actionable paint primitives. An
        // unrelated painted sibling or hit target must not be reordered.
        for (out.boxes[0..out.result.boxes_written], 0..) |other, i| {
            if (i == self.owner or !intersects(other.geometry.rect, marker.rect)) continue;
            if (other.geometry.actionable or (i > self.owner and (other.background_color != null or other.border_edges != null or other.geometry.line_count != 0)))
                return error.UnsupportedCompoundButton;
        }
        const j = out.result.boxes_written;
        if (j + 2 > out.boxes.len) return error.InputLimit;
        const button = &out.boxes[self.owner];
        button.geometry.horizontal = h;
        button.geometry.actionable = marker.visible != null;
        button.control_group = marker.id;
        button.control_group_scroll_y = opt.scroll_y;
        button.background_color = self.member.background;
        button.border_edges = self.member.edges;
        button.radii = self.member.radii;
        button.used_padding = self.member.pads;
        button.color = self.member.foreground;
        button.control = false;
        button.intrinsic_overlay = true;
        try appendControlLabel(out, self.owner, marker.id, self.member, h.x_px64 + self.label_x_64, v.y_64 + self.label_y_64, v.y_64 + self.label_baseline_64);
        if (marker.visible == null) return;
        const icon = try RowStage.geometry(self.absolute(h, v, self.svg_rect), @as(u32, self.svg_node) + 1, false, opt, out.result.lines_written);
        const raw = self.absolute(h, v, self.caret_rect);
        const caret_v: layout.VerticalGeometry = .{ .y_64 = raw.y, .height_64 = raw.height };
        const snapped = caret_v.snapRect((raw.x + 32) / 64, raw.width / 64);
        const caret = try RowStage.geometry(.{ .x = snapped.x * 64, .y = snapped.y * 64, .width = snapped.width * 64, .height = snapped.height * 64 }, marker.id + (@as(u32, 1) << 30), false, opt, out.result.lines_written);
        out.boxes[j] = .{ .geometry = icon, .color = null, .source_node = icon.id, .control = false, .disabled = false, .paint_order = button.paint_order, .intrinsic_overlay = true };
        out.boxes[j + 1] = .{ .geometry = caret, .color = null, .source_node = 0, .control = false, .disabled = false, .border_edges = self.caret_edges, .paint_order = button.paint_order, .intrinsic_overlay = true };
        @memset(out.spans[j..][0..2], .{});
        try out.appendSvg(j, self.svg, false);
        out.result.boxes_written += 2;
    }

    fn absolute(_: CompoundIconControl, h: layout.HorizontalGeometry, v: layout.VerticalGeometry, input: fixed_row.Rect) fixed_row.Rect {
        return .{ .x = h.x_px64 + input.x, .y = v.y_64 + input.y, .width = input.width, .height = input.height };
    }
};

fn appendControlLabel(out: *Frame, box: usize, source_id: u32, member: StaticControlGroup.Member, x: u32, y: u32, baseline: u32) !void {
    const ln = out.result.lines_written;
    if (ln == out.lines.len or member.label.len > out.labels.len - out.used) return error.InputLimit;
    const start = out.used;
    @memcpy(out.labels[start..][0..member.label.len], member.label);
    var pen = x;
    for (member.positions, 0..) |position, j| {
        if (position.draw_pen_65536 / 1024 != pen - x) return error.UnsupportedControlGroupShaping;
        out.glyph_origins_64[start + j] = pen;
        out.glyph_draw_sub64[start + j] = @intCast(position.draw_pen_65536 % 1024);
        pen += position.layout_advance_64;
    }
    const lv: layout.VerticalGeometry = .{ .y_64 = y, .height_64 = member.metrics.advanceY() };
    out.lines[ln] = .{
        .node_id = source_id,
        .byte_start = 0,
        .byte_end = member.label.len,
        .rect = lv.toRect(x / 64, layout.ceilPx(pen - x + x % 64)),
        .font = .{ .face_id = member.metrics.face.face_id, .font_px = member.metrics.font_px, .baseline_64 = baseline, .x_64 = x, .advance_64 = pen - x, .top_64 = lv.y_64, .line_height_64 = lv.height_64 },
    };
    out.spans[box] = .{ .start = start, .len = member.label.len };
    out.boxes[box].geometry.first_line = ln;
    out.boxes[box].geometry.line_count = 1;
    out.used += member.label.len;
    out.result.lines_written += 1;
}

fn measuredControlLine(computed: cascade.Computed, face: layout.FaceMetrics) !layout.TextMetrics {
    const line = if (computed.style.line_height) |height| value: {
        const used = try height.used(computed.font_px);
        break :value if (used == .px) used.px else @as(f64, @floatFromInt(face.normal_line_height));
    } else @as(f64, @floatFromInt(face.normal_line_height));
    const px64 = @floor(line * 64);
    if (!std.math.isFinite(px64) or px64 < 64 or px64 > layout.max_metric * 64)
        return error.UnsupportedControlGroup;
    const height: u32 = @intFromFloat(px64);
    return .{ .face = face, .font_px = computed.font_px, .line_height = layout.ceilPx(height), .line_height_64 = height };
}

fn stockControlRun(alloc: std.mem.Allocator, provider: TextMetricsProvider, computed: cascade.Computed, label: []const u8) !struct { metrics: layout.TextMetrics, positions: []const PositionedAsciiGlyph, width: u32 } {
    if (!usedFontFeatures(computed).isNormal()) return error.UnsupportedFontFeatureScope;
    const positions = try alloc.alloc(PositionedAsciiGlyph, label.len);
    const req: FontRequest = .{
        .family = computed.style.font_family,
        .font_px = computed.font_px,
        .weight = weightFor(computed),
        .letter_spacing_px = computed.style.letter_spacing orelse 0,
        .ligatures = computed.style.font_variant_ligatures orelse .normal,
        .text = label,
    };
    const position = provider.position_local_ascii orelse provider.position_ascii orelse return error.UnsupportedControlGroupShaping;
    const face = position(provider.ctx, req, positions) orelse return error.UnsupportedControlGroupShaping;
    const metrics = try measuredControlLine(computed, face);
    var width: u32 = 0;
    for (positions) |glyph| {
        const advance = glyph.layout_advance_64;
        width = std.math.add(u32, width, advance) catch return error.UnsupportedControlGroupShaping;
        if (advance == 0) return error.UnsupportedControlGroupShaping;
    }
    return .{ .metrics = metrics, .positions = positions, .width = width };
}

const TableAt = struct {
    x_64: u32 = 0,
    y_64: u32 = 0,
    width_64: u32,
    // Set for the final positioned publication only, after reflow has
    // proved the actual used padding box of this no-inset wrapper.
    scrollport_block_64: ?u32 = null,
};

const ResponsiveTable = struct {
    plan: usize,
    source: u16,
    computed: ?cascade.Computed = null,
    width_64: u32 = 0,
    height: u32 = 0,

    fn wrapperStyle(s: cascade.Style) bool {
        return (s.display == null or s.display == .block) and
            (s.position orelse .static) == .static and (s.float orelse .none) == .none and
            (s.clear orelse .none) == .none and !s.hasColumns() and !hasTranslation(s) and !s.hasCornerPaint() and
            !hasPhysicalBorder(s) and s.box_shadow == null and s.outline_style == null and !hasBackgroundImage(s) and
            (s.opacity orelse 1) == 1 and !hiddenVisibility(s) and (s.filter == null or s.filter == .none) and
            s.width == null and s.min_width == null and s.max_width == null and
            s.height == null and s.min_height == null and s.max_height == null and
            s.aspect_ratio == null and zeroRowMargins(s) and
            std.meta.eql(paddingFor(s, 0), @as(?layout.Insets, null));
    }

    fn onlyChild(doc: dom.Document, parent: usize) ?u16 {
        var found: ?u16 = null;
        for (doc.nodes[parent + 1 ..], parent + 1..) |node, i| {
            if (!isDescendant(doc, i, parent)) break;
            if (node.parent != @as(u16, @intCast(parent))) continue;
            if (node.kind == .text and dom.trim(node.value).len == 0) continue;
            if (node.kind != .element or !dom.eq(node.value, "table") or found != null) return null;
            found = @intCast(i);
        }
        return found;
    }

    fn usedWidth(box: layout.Box) u32 {
        return if (box.horizontal) |h| h.content_px64 else box.rect.width * table_unit;
    }

    fn compose(self: ResponsiveTable, alloc: std.mem.Allocator, scratch: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, arena: std.mem.Allocator, opt: layout.Options, provider: TextMetricsProvider, ahem: bool, decoded: bool, resolver: ?CharacterReferenceResolver, at: TableAt) !*Frame {
        if (at.width_64 == 0 or at.width_64 > opt.width * table_unit) return error.UnsupportedResponsiveTableScope;
        const frame = try scratch.create(Frame);
        frame.* = .{};
        frame.fallback_text_color = .{ .r = 0, .g = 0, .b = 0 };
        if (!try composeStaticTable(alloc, doc, indexes, sheet, shell, arena, opt, provider, ahem, decoded, resolver, true, frame, self.source, self.computed orelse return error.UnsupportedResponsiveTableScope, 0, 0, 0, 0, at))
            return error.UnsupportedResponsiveTableScope;
        return frame;
    }

    fn publish(self: ResponsiveTable, out: *Frame, picture: *const Frame, at: TableAt) !void {
        const n = picture.result.boxes_written;
        const m = picture.result.lines_written;
        const box_base = out.result.boxes_written;
        const line_base = out.result.lines_written;
        const byte_base = out.used;
        if (n > out.boxes.len - box_base or m > out.lines.len - line_base or picture.used > out.labels.len - byte_base)
            return error.InputLimit;
        const left = snapTableEdge(at.x_64);
        const top = snapTableEdge(at.y_64);
        const right = snapTableEdge(at.x_64 + at.width_64);
        const bottom = snapTableEdge(at.y_64 + self.height * table_unit);
        // No clipping approximation: prove all real stages are inside
        // the zero-offset auto scrollport, so it has no scroll range.
        for (picture.boxes[0..n]) |cell| {
            const box = cell.geometry.rect;
            if (cell.geometry.actionable or box.x < left or box.y < top or box.x + box.width > right or box.y + box.height > bottom)
                return error.UnsupportedResponsiveTableScope;
        }
        @memcpy(out.labels[byte_base..][0..picture.used], picture.labels[0..picture.used]);
        @memcpy(out.lines[line_base..][0..m], picture.lines[0..m]);
        for (picture.boxes[0..n], 0..) |cell, i| {
            var copy = cell;
            const dest = box_base + i;
            const span = picture.spans[i];
            if ((copy.geometry.id & 0x8000_0000) != 0) copy.geometry.id = 0x8000_0000 + @as(u32, @intCast(dest));
            copy.geometry.first_line += line_base;
            for (picture.lines[cell.geometry.first_line..][0..cell.geometry.line_count]) |line|
                for (line.byte_start..line.byte_end) |j| {
                    out.glyph_origins_64[byte_base + span.start + j] = picture.glyph_origins_64[span.start + j];
                    if (picture.substituted_ascii_count != 0) return error.UnsupportedFontFeatureScope;
                    out.glyph_draw_sub64[byte_base + span.start + j] = picture.glyph_draw_sub64[span.start + j];
                };
            out.spans[dest] = .{ .start = byte_base + span.start, .len = span.len };
            out.boxes[dest] = copy;
        }
        out.used += picture.used;
        out.result.boxes_written += n;
        out.result.lines_written += m;
    }
};

const NestedTable = struct {
    plan: usize,
    parent: usize,
    picture: *const Frame,
    width_px: u32,

    fn width(host: Plan) !u32 {
        const style = host.style;
        if (host.flow_parent != null or host.flex_item or host.flex_row != null or host.grid_template != null or host.columns != null or
            host.block or host.generated or host.navigation_href != null or
            (style.position orelse .static) != .static or hasTranslation(style) or style.aspect_ratio != null or
            style.min_width != null or style.max_width != null or style.height != null or style.min_height != null or style.max_height != null or
            (style.float orelse .none) != .none or (style.clear orelse .none) != .none or
            (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
            (style.opacity orelse 1) != 1 or style.hasCornerPaint() or style.box_shadow != null or
            hiddenVisibility(style) or (style.outline_style != null and style.outline_style != .none))
            return error.UnsupportedNestedTableScope;
        const declared = style.width orelse return error.UnsupportedNestedTableScope;
        if (declared != .px) return error.UnsupportedNestedTableScope;
        const left = try tablePadding(style.padding_left);
        const right = try tablePadding(style.padding_right);
        const edges = host.border_edges orelse BorderEdges{};
        const result = if (style.box_sizing == .border_box)
            declared.px -| (left + right + edges.left.width + edges.right.width)
        else
            declared.px;
        if (result == 0 or result > layout.max_viewport_axis) return error.UnsupportedNestedTableScope;
        return result;
    }

    fn overlaps(lhs: layout.Rect, rhs: layout.Rect) bool {
        return lhs.width != 0 and lhs.height != 0 and rhs.width != 0 and rhs.height != 0 and
            lhs.x < rhs.x + rhs.width and rhs.x < lhs.x + lhs.width and lhs.y < rhs.y + rhs.height and rhs.y < lhs.y + lhs.height;
    }

    fn publish(self: NestedTable, out: *Frame, placed: []const layout.Box, blocks: []const layout.Block, opt: layout.Options) !void {
        const marker = placed[self.plan];
        const enclosing = placed[self.parent];
        if (marker.precise != null or marker.horizontal != null or marker.actionable or marker.line_count != 0 or
            enclosing.precise != null or enclosing.horizontal != null or enclosing.actionable or enclosing.line_count != 0 or
            marker.rect.width != self.width_px or marker.rect.height != self.picture.result.document_height or
            marker.rect.x < enclosing.rect.x or marker.rect.y < enclosing.rect.y or
            marker.rect.x + marker.rect.width > enclosing.rect.x + enclosing.rect.width or
            marker.rect.y + marker.rect.height > enclosing.rect.y + enclosing.rect.height)
            return error.UnsupportedNestedTableScope;
        // Isolated siblings may appear before or after the table. An
        // overlap would need insertion into a richer scoped paint tree.
        for (placed, blocks, 0..) |box, block, i| {
            if (i == self.plan or i == self.parent) continue;
            const ink = out.boxes[i];
            if (overlaps(marker.rect, box.rect) or box.visible_text_overflow or box.continuations != null or
                ink.outline != null or ink.exterior_shadow != null or
                block.floating != null or block.columns != null or block.flex_item or block.flex_row != null or block.grid_template != null)
                return error.UnsupportedNestedTableScope;
            if (box.line_count != 0) {
                const font = block.font orelse return error.UnsupportedNestedTableScope;
                if (!font.face.tight_cell_ink or
                    (font.line_height_64 orelse font.line_height * table_unit) < font.face.ascent_64 + font.face.descent_64)
                    return error.UnsupportedNestedTableScope;
            }
        }
        const stage = self.picture;
        const line_base = out.result.lines_written;
        const box_base = out.result.boxes_written;
        const byte_base = out.used;
        if (stage.result.lines_written > out.lines.len - line_base or stage.result.boxes_written > out.boxes.len - box_base or stage.used > out.labels.len - byte_base)
            return error.InputLimit;
        const dx = marker.rect.x * table_unit;
        const dy = marker.rect.y * table_unit;
        @memcpy(out.labels[byte_base..][0..stage.used], stage.labels[0..stage.used]);
        for (stage.lines[0..stage.result.lines_written], out.lines[line_base..][0..stage.result.lines_written]) |incoming, *line| {
            line.* = incoming;
            line.rect.x += marker.rect.x;
            line.rect.y += marker.rect.y;
            if (line.font) |*font| {
                font.x_64 += dx;
                font.top_64 += dy;
                font.baseline_64 += dy;
            }
        }
        for (stage.boxes[0..stage.result.boxes_written], 0..) |incoming, i| {
            const at = box_base + i;
            var there = incoming;
            const span = stage.spans[i];
            const box = &there.geometry;
            if ((box.id & 0x8000_0000) != 0) box.id = 0x8000_0000 + @as(u32, @intCast(at));
            box.rect.x += marker.rect.x;
            box.rect.y += marker.rect.y;
            box.first_line += line_base;
            if (box.precise) |*v| v.y_64 += dy;
            if (box.horizontal) |*h| h.x_px64 += dx;
            const clipped = layout.clipVertical(box.rect, box.precise, opt.height, opt.scroll_y);
            box.visible = if (clipped) |c| c.rect else null;
            box.visible_precise = if (clipped) |c| c.precise else null;
            for (stage.lines[incoming.geometry.first_line..][0..incoming.geometry.line_count]) |line|
                for (line.byte_start..line.byte_end) |j| {
                    out.glyph_origins_64[byte_base + span.start + j] = stage.glyph_origins_64[span.start + j] + dx;
                    if (stage.substituted_ascii_count != 0) return error.UnsupportedFontFeatureScope;
                    out.glyph_draw_sub64[byte_base + span.start + j] = stage.glyph_draw_sub64[span.start + j];
                };
            out.spans[at] = .{ .start = byte_base + span.start, .len = span.len };
            out.boxes[at] = there;
        }
        out.used += stage.used;
        out.result.boxes_written += stage.result.boxes_written;
        out.result.lines_written += stage.result.lines_written;
    }
};
fn checkTableTypography(in: *cascade.Style) !void {
    if (in.direction == .rtl) return error.UnsupportedTextDirection;
    in.direction = null;
    if (in.text_align == .justify or (in.text_align_last orelse .auto) != .auto)
        return error.UnsupportedTableStyle;
    in.text_align_last = null;
    if ((in.white_space orelse .normal) != .normal or (in.overflow_wrap orelse .normal) != .normal or
        (in.text_transform orelse .none) != .none or (in.text_decoration_line orelse .none) != .none)
        return error.UnsupportedTableStyle;
    in.white_space = null;
    in.text_wrap_mode = null;
    in.overflow_wrap = null;
    in.text_transform = null;
    in.text_decoration_line = null;
    // The shorthand expands its initial ligature value explicitly. This
    // table path knows normal shaping only; preserve the no-ligatures guard.
    if ((in.font_variant_ligatures orelse .normal) != .normal) return error.UnsupportedTableStyle;
    in.font_variant_ligatures = null;
    if ((in.font_variant_numeric orelse .normal) != .normal) return error.UnsupportedTableStyle;
    in.font_variant_numeric = null;
    // The font shorthand also emits explicit initial OpenType settings.
    // Only the measured normal table text path may clear these fields.
    if (!(in.font_feature_settings orelse cascade.FontFeatures{}).isNormal() or
        (in.font_variation_settings orelse .normal) != .normal) return error.UnsupportedTableStyle;
    in.font_feature_settings = null;
    in.font_variation_settings = null;
    in.font_size = null;
    in.font_family = null;
    in.font_weight = null;
    in.line_height = null;
    in.color = null;
    in.text_align = null;
    in.caption_side = null;
    if (in.background_clip != null and in.background_clip != .border_box) return error.UnsupportedTableStyle;
    in.background_clip = null;
}

fn tableOpaque(color: ?cascade.Color) !?cascade.Color {
    const rgb = color orelse return null;
    return switch (rgb.a) {
        0 => null,
        255 => rgb,
        else => error.UnsupportedTableStyle,
    };
}

fn tableMargin(value: ?cascade.MarginLength) !u32 {
    if (value) |m| if (m == .px and m.px >= 0 and m.px <= layout.max_viewport_axis) return @intCast(m.px);
    if (value == null) return 8;
    return error.UnsupportedTableStyle;
}

fn tablePadding(value: ?cascade.PaddingLength) !u32 {
    if (value) |p| return if (p == .px and p.px <= layout.max_viewport_axis) p.px else error.UnsupportedTableStyle;
    return 0;
}

fn snapTableEdge(pos: u32) u32 {
    return (pos + table_unit / 2) / table_unit;
}

fn tableBox(raw: auto_table.Rect, x: u32, y: u32, id: u32, first: usize, count: usize, opt: layout.Options, snap_pinned: bool, location: ?TableAt) !layout.Box {
    const x64 = (if (location) |where| where.x_64 else x * table_unit) + raw.x;
    const fractional_inline = x64 % table_unit != 0 or raw.width % table_unit != 0;
    if (fractional_inline and !snap_pinned) return error.UnsupportedTablePaintPrecision;
    const y64 = (if (location) |where| where.y_64 else y * table_unit) + raw.y;
    const v: layout.VerticalGeometry = .{ .y_64 = y64, .height_64 = raw.height };
    // Pinned first-frame table paint snaps shared edges, not individual
    // widths: both neighbors consume the same physical pixel boundary.
    const paint_v: layout.VerticalGeometry = if (snap_pinned) .{
        .y_64 = snapTableEdge(y64) * table_unit,
        .height_64 = (snapTableEdge(y64 + raw.height) - snapTableEdge(y64)) * table_unit,
    } else v;
    const rect = paint_v.toRect(snapTableEdge(x64), snapTableEdge(x64 + raw.width) - snapTableEdge(x64));
    const clipped = layout.clipVertical(rect, paint_v.optional(), opt.height, opt.scroll_y);
    return .{
        .id = id,
        .rect = rect,
        .visible = if (clipped) |c| c.rect else null,
        .first_line = first,
        .line_count = count,
        .actionable = false,
        .precise = paint_v.optional(),
        .horizontal = if (fractional_inline) .{
            .x_px64 = x64,
            .width_px64 = raw.width,
            .content_px64 = raw.width,
        } else null,
        .visible_precise = if (clipped) |c| c.precise else null,
    };
}

fn tableBackground(next: *Frame, raw: auto_table.Rect, left: u32, top: u32, source: u32, paint: ?cascade.Color, opt: layout.Options, snap_pinned: bool, location: ?TableAt) !void {
    if (paint == null) return;
    const i = next.result.boxes_written;
    if (i == next.boxes.len) return error.InputLimit;
    next.boxes[i] = .{
        .geometry = try tableBox(raw, left, top, 0x8000_0000 + @as(u32, @intCast(i)), 0, 0, opt, snap_pinned, location),
        .source_node = source,
        .background_color = paint,
        .color = null,
        .control = false,
        .disabled = false,
    };
    next.spans[i] = .{};
    next.result.boxes_written += 1;
}

fn tableCompute(alloc: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, arena: std.mem.Allocator, index: usize, parent: cascade.Computed) !cascade.Computed {
    var gen: GeneratedBoxes = .{};
    const result = try compute(sheet, doc, indexes, index, parent, arena, alloc, shell, &gen, null);
    if (result.style.display != .none and (result.style.text_wrap_style == .balance or
        (result.style.text_wrap_style != null and (result.style.white_space orelse .normal) != .normal)))
        return error.UnsupportedTextWrapBalance;
    if (gen.active() or gen.first_letter != null or sizeContainer(result.style) or
        (result.style.display != .none and (result.style.appearance != null or result.style.isolation == .isolate or clipTag(result.style.clip_path) == .empty_border_box or hasBackgroundImage(result.style))))
        return error.UnsupportedTableStyle;
    return result;
}

/// Narrow standalone normal-flow table. Verify actual styles and structure;
/// all scratch boxes remain private until native text and paint succeed.
fn standaloneTable(alloc: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, arena: std.mem.Allocator, opt: layout.Options, provider: TextMetricsProvider, ahem: bool, decoded: bool, resolver: ?CharacterReferenceResolver, pinned_stock: bool, next: *Frame) !bool {
    var root: ?u16 = null;
    var body: ?u16 = null;
    var table: ?u16 = null;
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        if (dom.eq(node.value, "html")) {
            if (root != null or node.parent != null) return false;
            root = @intCast(i);
        } else if (dom.eq(node.value, "body")) {
            if (body != null or root == null or node.parent != root) return false;
            body = @intCast(i);
        } else if (dom.eq(node.value, "table")) {
            if (table != null) return false;
            table = @intCast(i);
        }
    }
    const ti = table orelse return false;
    if (root == null or body == null or doc.nodes[ti].parent != body) return false;
    for (doc.nodes, 0..) |node, i| {
        if (i == ti or isDescendant(doc, i, ti)) continue;
        if (node.kind == .text) {
            if (dom.trim(node.value).len != 0 and
                (if (node.parent) |p| !isAny(doc.nodes[p].value, &.{ "style", "title" }) else true)) return false;
        } else if (!isAny(node.value, &.{ "html", "head", "body", "style", "link", "meta", "title" })) return false;
    }
    if (indexes[ti].attrs.hidden or indexes[body.?].attrs.hidden or indexes[root.?].attrs.hidden) return false;
    const root_cs = try tableCompute(alloc, doc, indexes, sheet, shell, arena, root.?, .{});
    const body_cs = try tableCompute(alloc, doc, indexes, sheet, shell, arena, body.?, root_cs);
    const table_cs = try tableCompute(alloc, doc, indexes, sheet, shell, arena, ti, body_cs);
    if (hiddenVisibility(root_cs.style) or hiddenVisibility(body_cs.style) or hiddenVisibility(table_cs.style))
        return error.UnsupportedVisibilityScope;
    if (root_cs.style.display == .none or body_cs.style.display == .none or table_cs.style.display == .none or
        table_cs.style.border_collapse == null) return false;
    const scopes: TableScope = .{ .indexes = indexes };
    if (!TableScope.permit(&scopes, root.?, .table) or !TableScope.permit(&scopes, body.?, .table)) return error.UnsupportedTableStyle;
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element or !isAny(node.value, &.{ "head", "style", "link", "meta", "title" })) continue;
        const meta = try tableCompute(alloc, doc, indexes, sheet, shell, arena, i, root_cs);
        if (meta.style.display != null and meta.style.display != .none) return error.UnsupportedTableStyle;
    }
    var root_style = root_cs.style;
    var body_style = body_cs.style;
    try checkTableTypography(&root_style);
    try checkTableTypography(&body_style);
    const root_bg = try tableOpaque(root_style.background_color);
    const body_bg = try tableOpaque(body_style.background_color);
    root_style.background_color = null;
    body_style.background_color = null;
    const left = try tableMargin(body_style.margin_left);
    const right = try tableMargin(body_style.margin_right);
    const top = try tableMargin(body_style.margin_top);
    const bottom = try tableMargin(body_style.margin_bottom);
    body_style.margin_left = null;
    body_style.margin_right = null;
    body_style.margin_top = null;
    body_style.margin_bottom = null;
    const authored_precision = if (table_cs.style.width) |width| switch (width) {
        .percent, .fractional_px, .fractional_percent => pinned_stock,
        else => false,
    } else false;
    // These two shells may carry the global box-sizing reset only when
    // every other geometric declaration is still absent below.
    if (authored_precision) {
        root_style.box_sizing = null;
        body_style.box_sizing = null;
    }
    if (!std.meta.eql(root_style, cascade.Style{}) or !std.meta.eql(body_style, cascade.Style{}) or left + right >= opt.width or
        (root_bg != null and body_bg != null)) return error.UnsupportedTableStyle;
    next.canvas_color = root_bg orelse body_bg orelse cascade.Color{ .r = 255, .g = 255, .b = 255 };
    next.fallback_text_color = .{ .r = 0, .g = 0, .b = 0 };

    return composeStaticTable(alloc, doc, indexes, sheet, shell, arena, opt, provider, ahem, decoded, resolver, pinned_stock, next, ti, table_cs, left, right, top, bottom, null);
}

/// Shared native intrinsic/track/paint compiler. A nested caller supplies a
/// proved local containing width and later confirms its final placement.
fn composeStaticTable(alloc: std.mem.Allocator, doc: dom.Document, indexes: []const NodeInfo, sheet: *const cascade.Program, shell: ImpliedShell, arena: std.mem.Allocator, opt: layout.Options, provider: TextMetricsProvider, ahem: bool, decoded: bool, resolver: ?CharacterReferenceResolver, pinned_stock: bool, next: *Frame, ti: u16, table_cs: cascade.Computed, left: u32, right: u32, top: u32, bottom: u32, location: ?TableAt) !bool {
    const authored_precision = if (table_cs.style.width) |width| switch (width) {
        .percent, .fractional_px, .fractional_percent => pinned_stock,
        else => false,
    } else false;
    const scopes: TableScope = .{ .indexes = indexes };
    const shape = try table_shape.lower(doc, ti, .{ .ctx = &scopes, .admit = TableScope.permit });
    if (shape.cell_count + 2 * shape.row_count + 2 > layout.max_blocks) return error.UnsupportedTableShape;
    const computed = try arena.alloc(cascade.Computed, doc.nodes.len);
    const cells = try arena.alloc(TableText, shape.cell_count);
    const intrinsic = try arena.alloc(auto_table.Intrinsic, shape.cell_count);
    const row_paint = try arena.alloc(?cascade.Color, shape.row_count);
    const available = if (location) |where| where.width_64 else (opt.width - left - right) * table_unit;
    var table_width: auto_table.Width = .{ .auto = available };
    var table_bg: ?cascade.Color = null;
    var snap_pinned = false;
    var table_margin_after: u32 = 0;
    var caption: ?TableCaption = null;
    var c: usize = 0;
    var r: usize = 0;
    for (doc.nodes[ti..], ti..) |node, i| {
        if (i != ti and !isDescendant(doc, i, ti)) break;
        if (node.kind != .element) continue;
        const cs = if (i == ti) table_cs else try tableCompute(alloc, doc, indexes, sheet, shell, arena, i, computed[node.parent.?]);
        if (hiddenVisibility(cs.style)) return error.UnsupportedVisibilityScope;
        computed[i] = cs;
        var unmodeled = cs.style;
        try checkTableTypography(&unmodeled);
        if (i == ti) {
            if (unmodeled.border_collapse != .collapse) return error.UnsupportedTableStyle;
            unmodeled.border_collapse = null;
            // This semantic table is in normal block flow, never inline-table.
            // Its own vertical-align does not set the alignment of its cells.
            if (unmodeled.vertical_align) |alignment|
                if (alignment == .top) {
                    unmodeled.vertical_align = null;
                };

            if (unmodeled.width) |w| {
                switch (w) {
                    .px => |px| {
                        if (px > layout.max_viewport_axis) return error.UnsupportedTableStyle;
                        table_width = .{ .definite = px * table_unit };
                    },
                    .percent => |pct| {
                        if (!pinned_stock or pct > 100) return error.UnsupportedTableStyle;
                        table_width = .{ .definite = @intCast(@as(u64, available) * pct / 100) };
                        snap_pinned = true;
                    },
                    .fractional_percent, .fractional_px => |coefficient| {
                        if (!pinned_stock) return error.UnsupportedTableStyle;
                        const authored: layout.FractionalWidth = .{
                            .significand = coefficient.significand,
                            .scale = coefficient.scale,
                            .unit = if (w == .fractional_percent) .percent else .px,
                        };
                        table_width = .{ .definite = try authored.resolve(available) };
                        snap_pinned = true;
                    },
                    else => return error.UnsupportedTableStyle,
                }
            }
            unmodeled.width = null;
            if (snap_pinned) {
                // No table padding or top/side borders are admitted here;
                // the two width boxes are therefore equivalent.
                unmodeled.box_sizing = null;
                table_margin_after = if (unmodeled.margin_bottom) |length| try tableMargin(length) else 0;
                if (table_margin_after != 0 and bottom != 0) return error.UnsupportedTableStyle;
                unmodeled.margin_bottom = null;
            }
            table_bg = try tableOpaque(unmodeled.background_color);
            unmodeled.background_color = null;
        } else if (shape.caption != null and shape.caption.? == i) {
            // Only a genuine empty caption box with ordinary geometry is
            // admitted. Never hide a nested/text caption or assume no box
            // merely because the table uses the bottom keyword.
            for (doc.nodes[i + 1 ..]) |child| {
                if (child.parent != @as(u16, @intCast(i))) break;
                if (child.kind != .text or dom.trim(child.value).len != 0)
                    return error.UnsupportedTableCaptionText;
            }
            const height = if (unmodeled.height) |h| switch (h) {
                .px => |px| if (px <= layout.max_viewport_axis) px else return error.UnsupportedTableStyle,
                .auto => 0,
                else => return error.UnsupportedTableStyle,
            } else 0;
            const vpad = try tablePadding(unmodeled.padding_top) + try tablePadding(unmodeled.padding_bottom);
            const hpad = try tablePadding(unmodeled.padding_left) + try tablePadding(unmodeled.padding_right);
            caption = .{
                .geometry = .{
                    .height = (height + vpad) * table_unit,
                    .side = if ((cs.style.caption_side orelse .top) == .top) .top else .bottom,
                },
                .min_width = hpad * table_unit,
                .paint = try tableOpaque(unmodeled.background_color),
                .node = @intCast(i),
            };
            unmodeled.height = null;
            unmodeled.padding_top = null;
            unmodeled.padding_right = null;
            unmodeled.padding_bottom = null;
            unmodeled.padding_left = null;
            unmodeled.background_color = null;
        } else if (r < shape.row_count and shape.rows[r].node == i) {
            row_paint[r] = try tableOpaque(unmodeled.background_color);
            unmodeled.background_color = null;
            if (unmodeled.vertical_align) |v| if (v != .top and v != .bottom) return error.UnsupportedTableStyle;
            unmodeled.vertical_align = null;
            r += 1;
        } else if (c < shape.cell_count and shape.cells[c].node == i) {
            const row = doc.nodes[i].parent orelse unreachable;
            const owner = doc.nodes[row].parent orelse unreachable;
            const group = if (owner == ti) null else computed[owner].style.vertical_align;
            const vertical = unmodeled.vertical_align orelse computed[row].style.vertical_align orelse group orelse .baseline;
            if (vertical != .top and vertical != .bottom) return error.UnsupportedTableStyle;
            const shadow = if (unmodeled.box_shadow) |value| switch (value) {
                .none => null,
                .inset => |v| if (pinned_stock) v else return error.UnsupportedInsetShadowScope,
                .exterior => return error.UnsupportedExteriorShadowScope,
            } else null;
            unmodeled.box_shadow = null;
            var cell_typography = cs;
            if (shape.cells[c].kind == .header) {
                if (!cs.font_weight_authored) {
                    // UA th applies bolder relative to the row's inherited
                    // weight. Only the proved 400-to-700 static-face branch
                    // is admitted; author's declarations keep precedence.
                    if (!pinned_stock or weightFor(computed[row]) != 400) return error.UnsupportedTableStyle;
                    cell_typography.style.font_weight = 700;
                }
                if (!cs.text_align_authored and (cs.style.text_align orelse .start) == .start)
                    cell_typography.style.text_align = .center;
            }
            unmodeled.vertical_align = null;
            unmodeled.background_color = null;
            const pad: layout.Insets = .{
                .top = try tablePadding(unmodeled.padding_top),
                .bottom = try tablePadding(unmodeled.padding_bottom),
                .left = try tablePadding(unmodeled.padding_left),
                .right = try tablePadding(unmodeled.padding_right),
            };
            unmodeled.padding_left = null;
            unmodeled.padding_right = null;
            unmodeled.padding_top = null;
            unmodeled.padding_bottom = null;
            var border: BorderEdge = .{};
            if (unmodeled.borders) |b| {
                for ([_]cascade.BorderSide{ .top, .left, .right }) |side|
                    if (b.get(side).width != 0 or b.get(side).style == .hidden) return error.UnsupportedTableStyle;
                const winner = b.get(.bottom);
                if ((winner.width != 0 and winner.style != .solid) or winner.style == .hidden) return error.UnsupportedTableStyle;
                border = resolveBorderEdges(b, cs.style.color orelse next.fallback_text_color.?).bottom;
                if (border.width != 0 and (try tableOpaque(border.color)) == null) return error.UnsupportedTableStyle;
            }
            unmodeled.borders = null;
            var span: Span = .{ .start = next.used };
            for (doc.nodes[i + 1 ..]) |child| {
                if (child.parent != @as(u16, @intCast(i))) break;
                if (child.kind != .text) return error.UnsupportedTableShape;
                try normalize(next.labels[next.used..], &span, child.value, .normal, decoded, resolver);
            }
            next.used += span.len;
            const label = next.labels[span.start..][0..span.len];
            for (label) |ch| if (ch < ' ' or ch > '~') return error.UnsupportedTableStyle;
            var shapes: []const PositionedAsciiGlyph = &.{};
            var line_base: u32 = 0;
            var shaped_width: u32 = 0;
            const metrics = if (label.len == 0) null else m: {
                const result = try arena.create(layout.TextMetrics);
                result.* = try resolveTrustedMetrics(provider, cell_typography, label, false, ahem);
                if (result.face.tight_cell_ink) {
                    if (result.advanceY() < result.face.ascent_64 + result.face.descent_64) return error.UnsupportedTableStyle;
                    break :m result;
                }
                // Bounded CSS table bridge: single uninterrupted pinned
                // local run with proven glyph confinement and no fallback.
                if (!pinned_stock or !snap_pinned or (cell_typography.style.direction orelse .ltr) != .ltr)
                    return error.UnsupportedTableStyle;
                var ancestor: ?usize = i;
                while (ancestor) |k| {
                    const element = indexes[k].element orelse return error.UnsupportedTableStyle;
                    for (element.attributes) |attr| {
                        if (dom.eq(attr.name, "xml:lang")) return error.UnsupportedTableStyle;
                        if (dom.eq(attr.name, "lang") and !isAny(attr.value, &.{ "en", "en-us" }))
                            return error.UnsupportedTableStyle;
                    }
                    ancestor = if (doc.nodes[k].parent) |up| @as(usize, up) else null;
                }
                const position = provider.position_table_ascii orelse return error.UnsupportedTableStyle;
                const slots = try arena.alloc(PositionedAsciiGlyph, label.len);
                const face = position(provider.ctx, .{
                    .family = cell_typography.style.font_family,
                    .font_px = cell_typography.font_px,
                    .weight = weightFor(cell_typography),
                    .text = label,
                    .letter_spacing_px = cell_typography.style.letter_spacing orelse 0,
                    .ligatures = cell_typography.style.font_variant_ligatures orelse .normal,
                }, slots) orelse return error.UnsupportedTableRunShaping;
                if (face.face_id != result.face.face_id) return error.UnsupportedTableRunShaping;
                result.face = face;
                const asc = @as(i64, (face.ascent_64 + table_unit / 2) / table_unit * table_unit);
                const desc = @as(i64, (face.descent_64 + table_unit / 2) / table_unit * table_unit);
                // Blink uses pixel-sized metrics for an integer baseline
                // within the precise CSS strut, not round-each glyph math.
                const base = @divFloor(asc + @divFloor(@as(i64, result.advanceY()) - asc - desc, 2), table_unit) * table_unit;
                const ink = face.ordinary_single_line_ink orelse return error.UnsupportedTableRunShaping;
                if (base < ink.above or base + ink.below > result.advanceY()) return error.UnsupportedTableRunShaping;
                line_base = @intCast(base);
                for (slots) |slot| {
                    if (slot.layout_advance_64 == 0 or slot.draw_pen_65536 / 1024 != shaped_width)
                        return error.UnsupportedTableRunShaping;
                    shaped_width = try std.math.add(u32, shaped_width, slot.layout_advance_64);
                }
                shapes = slots;
                break :m result;
            };
            const block: layout.Block = .{ .id = @intCast(i + 1), .text = label, .font = metrics, .padding = pad };
            const measure: layout.InlineIntrinsic = if (metrics == null) .{ .min_64 = 0, .max_64 = 0 } else if (shapes.len != 0) .{ .min_64 = shaped_width, .max_64 = shaped_width } else try layout.intrinsicInlineSize(block);
            const inline_padding = (pad.left + pad.right) * table_unit;
            intrinsic[c] = .{ .min = measure.min_64 + inline_padding, .max = measure.max_64 + inline_padding };
            cells[c] = .{ .block = block, .edge = border, .span = span, .paint = try tableOpaque(cs.style.background_color), .color = cs.style.color, .align_bottom = vertical == .bottom, .shadow = shadow, .single_line_64 = intrinsic[c].max, .shaped = shapes, .shaped_baseline_64 = line_base };
            c += 1;
        } else if (isAny(node.value, &.{ "thead", "tbody", "tfoot" })) {
            if (unmodeled.vertical_align) |v| if (v != .top and v != .bottom) return error.UnsupportedTableStyle;
            unmodeled.vertical_align = null;
        }
        // A structural table border with zero used width contributes no
        // grid edge. Hidden borders still suppress neighboring cell edges
        // in the collapsed model and must remain unsupported here.
        if (i == ti or isAny(node.value, &.{ "thead", "tbody", "tfoot", "tr" })) {
            const inert_borders = if (unmodeled.borders) |b| ignored: {
                for (b.edges) |edge| if (edge.width != 0 or edge.style == .hidden) break :ignored false;
                break :ignored true;
            } else true;
            if (inert_borders and (unmodeled.border_width orelse 0) == 0) {
                unmodeled.borders = null;
                unmodeled.border_width = null;
                unmodeled.border_color = null;
            }
        }
        // In this profile the row/group/cell has no explicit size and
        // shares the table's tracks; box-sizing therefore cannot affect
        // a preferred dimension. Captions may have an authored height.
        if (authored_precision and (shape.caption == null or shape.caption.? != i))
            unmodeled.box_sizing = null;
        if (!std.meta.eql(unmodeled, cascade.Style{})) return error.UnsupportedTableStyle;
    }
    const tracks = try auto_table.resolveTracks(.{
        .table_width = table_width,
        .columns = shape.columns,
        .cells = intrinsic,
        .caption_min = if (caption) |cap| cap.min_width else 0,
    });
    return try emitStandaloneTable(next, &shape, tracks, cells, row_paint, table_bg, caption, left, right, top, bottom, opt, snap_pinned, table_margin_after, location);
}

fn emitStandaloneTable(next: *Frame, shape: *const table_shape.Shape, tracks: auto_table.Tracks, cells: []TableText, row_paint: []const ?cascade.Color, table_bg: ?cascade.Color, caption: ?TableCaption, left: u32, right: u32, top: u32, bottom: u32, opt: layout.Options, snap_pinned: bool, table_margin_after: u32, location: ?TableAt) !bool {
    const limit = if (location) |where| where.width_64 else (opt.width - left - right) * table_unit;
    if (tracks.width() == 0 or tracks.width() > limit) return error.UnsupportedTablePaintPrecision;
    if (location != null and !snap_pinned) return error.UnsupportedTablePaintPrecision;
    var rows: [auto_table.max_rows]auto_table.Row = undefined;
    for (0..shape.row_count) |r| {
        const start = r * shape.columns;
        const edge = cells[start].edge;
        var tallest: u32 = 0;
        for (cells[start..][0..shape.columns], 0..) |*cell, col| {
            if (!std.meta.eql(edge, cell.edge)) return error.UnsupportedTableStyle;
            const w = tracks.trackWidth(col).?;
            if (w == 0 or (w % table_unit != 0 and (!snap_pinned or w < cell.single_line_64)))
                return error.UnsupportedTablePaintPrecision;
            if (cell.shaped.len != 0) {
                if (w < cell.single_line_64 or next.result.lines_written == next.lines.len) return error.UnsupportedTablePaintPrecision;
                const face = cell.block.font.?;
                const pad = cell.block.padding.?;
                const line_height = face.advanceY();
                const free = w - cell.single_line_64;
                const offset = switch (face.alignment_last orelse face.alignment) {
                    .left => 0,
                    .center => free / 2,
                    .right => free,
                    .justify => return error.UnsupportedTablePaintPrecision,
                };
                const first = next.result.lines_written;
                next.lines[first] = .{
                    .node_id = cell.block.id,
                    .byte_start = 0,
                    .byte_end = cell.shaped.len,
                    .rect = undefined,
                    .font = .{
                        .face_id = face.face.face_id,
                        .font_px = face.font_px,
                        .baseline_64 = pad.top * table_unit + cell.shaped_baseline_64,
                        .x_64 = pad.left * table_unit + offset,
                        .advance_64 = cell.single_line_64 - (pad.left + pad.right) * table_unit,
                        .top_64 = pad.top * table_unit,
                        .line_height_64 = line_height,
                    },
                };
                next.result.lines_written += 1;
                cell.box = .{ .id = cell.block.id, .rect = undefined, .first_line = first, .line_count = 1, .visible = null, .actionable = false };
                cell.used_height = line_height + (pad.top + pad.bottom) * table_unit;
                tallest = @max(tallest, cell.used_height);
                continue;
            }
            const local_width = layout.ceilPx(w);
            cell.track_rounding_64 = local_width * table_unit - w;
            const sub: layout.Options = .{ .width = local_width, .height = opt.height, .outer = 0, .padding = 0, .gap = 0 };
            const first = next.result.lines_written;
            var boxes: [1]layout.Box = undefined;
            const measured = try layout.layout(&.{cell.block}, sub, &boxes, next.lines[first..]);
            next.result.lines_written += measured.lines_written;
            cell.box = boxes[0];
            cell.box.first_line = first;
            cell.used_height = measured.document_height_64 orelse measured.document_height * table_unit;
            tallest = @max(tallest, cell.used_height);
        }
        rows[r] = .{ .inner_height = tallest, .bottom_border = edge.width * table_unit };
    }
    const g = try auto_table.resolveBlock(tracks, rows[0..shape.row_count], if (caption) |cap| cap.geometry else null);
    // Do not infer zero range from the clipped or snapped paint boxes.
    // Compare exact used table tracks, caption/rows, and the in-flow
    // trailing margin with the actual wrapper padding box at px64.
    if (location) |outer| if (outer.scrollport_block_64) |block_64| {
        _ = @import("responsive_scrollport_fit.zig").ZeroRange.prove(
            .{ .inline_64 = outer.width_64, .block_64 = block_64 },
            .{
                .inline_start_64 = 0,
                .block_start_64 = 0,
                .extent = .{ .inline_64 = g.wrapper.width, .block_64 = g.wrapper.height },
                .trailing_block_margin_64 = table_margin_after * table_unit,
            },
        ) catch return error.UnsupportedResponsiveTableScope;
    };
    const total = (top + bottom + table_margin_after) * table_unit + g.wrapper.height;
    if (total > layout.max_document_height * table_unit) return error.UnsupportedTablePaintPrecision;
    next.result.document_height_64 = if (total % table_unit != 0) total else null;
    next.result.document_height = layout.ceilPx(total);
    const body: layout.VerticalGeometry = .{ .y_64 = top * table_unit, .height_64 = g.wrapper.height };
    next.body_geometry = body.toRect(left, opt.width - left - right);
    next.body_geometry_precision = body.optional();
    try tableBackground(next, g.grid, left, top, @as(u32, shape.table_node) + 1, table_bg, opt, snap_pinned, location);
    if (caption) |cap| {
        const cap_rect = g.caption orelse unreachable;
        try tableBackground(next, cap_rect, left, top, @as(u32, cap.node) + 1, cap.paint, opt, snap_pinned, location);
    }
    for (0..shape.row_count) |r| try tableBackground(next, .{
        .x = 0,
        .y = g.row_edges[r],
        .width = tracks.width(),
        .height = g.row_edges[r + 1] - g.row_edges[r],
    }, left, top, @as(u32, shape.rows[r].node) + 1, row_paint[r], opt, snap_pinned, location);

    for (cells, 0..) |cell, i| {
        const r = i / shape.columns;
        const rect = g.cell(r, i % shape.columns).?;
        const k = next.result.boxes_written;
        const align_offset = if (cell.align_bottom) rows[r].inner_height - cell.used_height else 0;
        const dy = (if (location) |where| where.y_64 else top * table_unit) + rect.y + align_offset + if (r != 0) rows[r - 1].bottom_border / 2 else @as(u32, 0);
        const dx = (if (location) |where| where.x_64 else left * table_unit) + rect.x;
        for (next.lines[cell.box.first_line..][0..cell.box.line_count]) |*line| {
            const font = &line.font.?;
            font.top_64 += dy;
            font.baseline_64 += dy;
            if (cell.shaped.len == 0 and cell.align_bottom and (font.font_px / 5 != @floor(font.font_px / 5) or
                @mod(font.baseline_64 - cell.block.font.?.face.ascent_64, table_unit) != 0))
                return error.UnsupportedTablePaintPrecision;
            if (cell.track_rounding_64 != 0) {
                const pad = cell.block.padding.?;
                const free_rounded = cell.track_rounding_64 + rect.width - (pad.left + pad.right) * table_unit - font.advance_64;
                const free_exact = free_rounded - cell.track_rounding_64;
                const alignment = cell.block.font.?.alignment_last orelse cell.block.font.?.alignment;
                font.x_64 -= switch (alignment) {
                    .left => 0,
                    .center => free_rounded / 2 - free_exact / 2,
                    .right => cell.track_rounding_64,
                    .justify => return error.UnsupportedTablePaintPrecision,
                };
            }
            font.x_64 += dx;
            const v: layout.VerticalGeometry = .{ .y_64 = font.top_64, .height_64 = font.line_height_64 };
            line.rect = v.toRect(font.x_64 / table_unit, layout.ceilPx(font.x_64 % table_unit + font.advance_64));
            if (cell.shaped.len != 0) {
                for (cell.shaped, 0..) |slot, j| {
                    next.glyph_origins_64[cell.span.start + j] = font.x_64 + slot.draw_pen_65536 / 1024;
                    next.glyph_draw_sub64[cell.span.start + j] = @intCast(slot.draw_pen_65536 % 1024);
                }
                continue;
            }
            var pen = font.x_64;
            for (line.byte_start..line.byte_end) |j| {
                const glyph = cell.block.clusterAt(j) orelse return error.UnsupportedText;
                if (glyph.byte_len != 1) return error.UnsupportedText;
                // In the pinned tight-cell profile, Chromium snaps
                // integer-advance glyph origins horizontally. The
                // CSS line and its intrinsic contribution stay precise.
                if (snap_pinned and (glyph.advance_64 % table_unit != 0 or
                    @mod(font.baseline_64 - cell.block.font.?.face.ascent_64, table_unit) != 0))
                    return error.UnsupportedTablePaintPrecision;
                next.glyph_origins_64[cell.span.start + j] = if (snap_pinned) snapTableEdge(pen) * table_unit else pen;
                pen += glyph.advance_64;
            }
        }
        next.spans[k] = cell.span;
        next.boxes[k] = .{
            .geometry = try tableBox(rect, left, top, cell.block.id, cell.box.first_line, cell.box.line_count, opt, snap_pinned, location),
            .source_node = cell.block.id,
            .background_color = cell.paint,
            .inset_shadow = cell.shadow,
            .color = cell.color,
            .control = false,
            .disabled = false,
            .used_padding = cell.block.padding.?,
        };
        next.result.boxes_written += 1;
    }
    for (0..shape.row_count) |r| if (g.bottomEdge(r)) |rect|
        try tableBackground(next, rect, left, top, 0, cells[r * shape.columns].edge.color, opt, snap_pinned, location);
    return true;
}

fn testTightTableFace(ctx: *const anyopaque, request: FontRequest) ?FaceMetrics {
    var face = fixtureMetricsProvider(ctx, request) orelse return null;
    face.tight_cell_ink = true;
    return face;
}

test "pinned table resolves UA bold face only for ordinary weight and preserves author normal" {
    const HeaderWitness = struct {
        expected: f64,
        observed: bool = false,
        fn resolve(raw: *const anyopaque, request: FontRequest) ?FaceMetrics {
            const state: *@This() = @ptrCast(@alignCast(@constCast(raw)));
            if (!std.mem.eql(u8, request.text, "Wii") or state.expected != request.weight) return null;
            state.observed = true;
            var fixture = request;
            fixture.weight = 700; // fixed test geometry after verifying the actual request
            return testTightTableFace(&test_face_context, fixture);
        }
    };
    const start = "<!doctype html><html><head><style>body{margin:0}table{border-collapse:collapse;font:400 12px/14px 'Owned Fixture'}tr{vertical-align:top}";
    const end = "</style></head><body><table><tbody><tr><th>Wii</th></tr></tbody></table></body></html>";
    var state: HeaderWitness = .{ .expected = 700 };
    const prefs: Preferences = .{
        .reference_runtime = .chromium_158_linux_headless_stock,
        .body_geometry = .standards_block_fixture,
        .text_metrics = .{ .ctx = &state, .resolve = HeaderWitness.resolve },
    };
    var trace: Certification = .{};
    var frame: Frame = .{};
    try buildWithPreferences(a, start ++ end, body_fixture_options, prefs, null, &trace, &frame);
    try std.testing.expect(state.observed);
    state = .{ .expected = 400 };
    try buildWithPreferences(a, start ++ "th{font-weight:400}" ++ end, body_fixture_options, prefs, null, &trace, &frame);
    try std.testing.expect(state.observed);
    state.observed = false;
    try std.testing.expectError(error.UnsupportedTableStyle, buildWithPreferences(a, start ++ "tr{font-weight:700}" ++ end, body_fixture_options, prefs, null, &trace, &frame));
    try std.testing.expect(!state.observed);
}

test "standalone table commits native text and retains prior frame after unsupported spans" {
    const css = "<!doctype html><html><head><style>body{margin:0}table{border-collapse:collapse;font:700 12px/14px 'Owned Fixture'}" ++
        "td{vertical-align:top;padding:2px;border-bottom:2px solid blue}</style></head><body>";
    const row = "</td><td>ii</td></tr></tbody></table></body></html>";
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture, .text_metrics = .{ .ctx = &test_face_context, .resolve = testTightTableFace } };
    var trace: Certification = .{};
    var frame: Frame = .{};
    try buildWithPreferences(a, css ++ "<table><tbody><tr><td>Wii" ++ row, body_fixture_options, prefs, null, &trace, &frame);
    const old = frame.result;
    const first = frame.boxes[0];
    try std.testing.expect(old.lines_written == 2);
    try std.testing.expectEqualStrings("Wii", frame.label(first.geometry.id).?);
    try std.testing.expectError(error.UnsupportedTableShape, buildWithPreferences(a, css ++ "<table><tbody><tr><td colspan=2>Wii" ++ row, body_fixture_options, prefs, null, &trace, &frame));
    try std.testing.expectEqualDeep(old, frame.result);
    try std.testing.expectEqualDeep(first, frame.boxes[0]);
    try std.testing.expectEqualStrings("Wii", frame.label(first.geometry.id).?);
}

test "nested percentage table retains native cell identity and transaction after unproved overflow" {
    const source = "<!doctype html><html><head><style>body{margin:0}section{width:90px;padding:2px;background:blue}" ++
        ".before{width:10px;height:7px;background:red}.after{width:20px;height:5px;background:green}" ++
        "table{border-collapse:collapse;width:100%}td{vertical-align:top;padding:2px;background:silver}" ++
        "</style></head><body><div class=before></div><section><table><tbody><tr><td></td><td></td></tr></tbody>" ++
        "</table></section><div class=after></div></body></html>";
    const prefs: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .text_metrics = .{ .ctx = &test_face_context, .resolve = testTightTableFace },
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, source, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 6), frame.result.boxes_written);
    try std.testing.expectEqual(@as(u32, 15), frame.boxes[3].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 9), frame.boxes[4].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 2), frame.boxes[4].geometry.rect.x);
    try std.testing.expectEqual(@as(u32, 45), frame.boxes[4].geometry.rect.width);
    try std.testing.expectEqual(@as(u32, 47), frame.boxes[5].geometry.rect.x);
    const old = frame.result;
    const cell = frame.boxes[4];
    const bad = try std.mem.replaceOwned(u8, a, source, "width:90px", "width:90px;min-width:80px");
    defer a.free(bad);
    try std.testing.expectError(error.UnsupportedNestedTableScope, buildWithPreferences(a, bad, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(old, frame.result);
    try std.testing.expectEqualDeep(cell, frame.boxes[4]);
}

test "inherited bottom caption has physical geometry and refusing its text preserves the frame" {
    const css = "<!doctype html><html><head><style>body{margin:0;caption-side:bottom}" ++
        "table{border-collapse:collapse;font:700 12px/14px 'Owned Fixture'}" ++
        "td{vertical-align:top;padding:2px;border-bottom:2px solid blue}" ++
        "caption{height:7px;background:green}</style></head><body><table>";
    const cells = "<tbody><tr><td>Wii</td><td>ii</td></tr></tbody></table></body></html>";
    const prefs: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .text_metrics = .{ .ctx = &test_face_context, .resolve = testTightTableFace },
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, css ++ "<caption></caption>" ++ cells, body_fixture_options, prefs, null, &receipt, &frame);
    const first = frame.boxes[0];
    const result = frame.result;
    try std.testing.expectEqual(@as(u32, 20), first.geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 7), first.geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 27), result.document_height);
    try std.testing.expectError(error.UnsupportedTableCaptionText, buildWithPreferences(a, css ++ "<caption>Wii</caption>" ++ cells, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(first, frame.boxes[0]);
    try std.testing.expectEqualDeep(result, frame.result);
}

test "pinned stock query knows deferred backdrop grammar but still certifies real declarations" {
    const Feature = viewport_media.FeatureState;
    for ([_][]const u8{
        "backdrop-filter:var(--tw)",
        "BACKDROP-FILTER:Var(--tw)",
        "backdrop-filter:var(--fallback,blur(2px))",
        "backdrop-filter:var(--tw) rubbish",
        "backdrop-filter:var(--tw,)",
    }) |decl| {
        try std.testing.expectEqual(Feature.supported, certifiedStockChromiumDeclarationSupport(decl));
    }
    for ([_][]const u8{
        "-webkit-backdrop-filter:var(--tw)",
        "backdrop-filter:var(no-custom-property)",
        "backdrop-filter:var(--tw",
        "future-filter:var(--tw)",
    }) |decl| try std.testing.expectEqual(Feature.unproven, certifiedStockChromiumDeclarationSupport(decl));
    try std.testing.expectEqual(Feature.supported, certifiedStockChromiumDeclarationSupport("backdrop-filter:blur(0)"));
    try std.testing.expectEqual(Feature.rejected, certifiedStockChromiumDeclarationSupport("backdrop-filter:blur(-5px)"));

    // Typed syntax can be admitted independently of the paint witness.
    try std.testing.expectEqual(Feature.supported, certifiedDeclarationSupport("backdrop-filter:blur(8px) saturate(2)"));

    const query = "@supports ((-webkit-backdrop-filter:var(--tw)) or (backdrop-filter:var(--tw)))";
    const html = "<!doctype html><style>p{color:red}" ++ query ++ "{p{color:green}}</style><p>Candidate</p>";
    var frame: Frame = .{};
    var receipt: Certification = .{};
    const prefs: Preferences = .{ .reference_runtime = .chromium_158_linux_headless_stock };
    try buildWithPreferences(a, html, test_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].color.?);
    const committed = frame.result;

    const active = "<!doctype html><style>" ++ query ++ "{p{backdrop-filter:blur(8px)}}</style><p>Not painted</p>";
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, active, test_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(committed, frame.result);
}

test "grid shorthand deferred query does not supply grid layout or unknown grammar" {
    const Feature = viewport_media.FeatureState;
    for ([_][]const u8{
        "grid:var(--tw)",
        "GRID:Var(--pending,none)",
        "grid:var(--tw) unchecked-until-substitution",
        "grid:var(--tw,)",
    }) |decl| {
        try std.testing.expectEqual(Feature.unproven, certifiedDeclarationSupport(decl));
        try std.testing.expectEqual(Feature.supported, certifiedStockChromiumDeclarationSupport(decl));
    }
    for ([_][]const u8{
        "grid:var(no-custom-property)",
        "grid:var(--tw",
        "grid-zig:var(--tw)",
    }) |decl| try std.testing.expectEqual(Feature.unproven, certifiedStockChromiumDeclarationSupport(decl));

    const query = "@supports (grid:var(--tw))";
    const html = "<!doctype html><style>p{color:red}" ++ query ++ "{p{color:green}}</style><p>Candidate</p>";
    var frame: Frame = .{};
    var receipt: Certification = .{};
    const prefs: Preferences = .{ .reference_runtime = .chromium_158_linux_headless_stock };
    try buildWithPreferences(a, html, test_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].color.?);
    const committed = frame.result;
    const active = "<!doctype html><style>" ++ query ++ "{p{grid:1fr / 1fr}}</style><p>Not painted</p>";
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, active, test_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(committed, frame.result);
}

test "certified fresh focus is positive-subject only and possible autofocus retains frame" {
    const css = "<!doctype html><style>body{margin:0}p{margin:0;height:10px;background:green}" ++
        "p:focus:not(:focus-visible){background:red}</style>";
    const initial: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
    };
    var trace: Certification = .{};
    var frame: Frame = .{};
    try buildWithPreferences(a, css ++ "<p tabindex=0></p>", body_fixture_options, initial, null, &trace, &frame);
    try std.testing.expectEqual(@as(usize, 1), trace.rules_requiring_initial_focus_absence);
    try std.testing.expectEqual(@as(usize, 0), trace.rules_requiring_initial_pointer_absence);
    const before = frame.boxes[0];
    const before_result = frame.result;
    var rejected: Certification = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, css ++ "<p tabindex=0 AuToFoCuS=''></p>", body_fixture_options, initial, null, &rejected, &frame));
    try std.testing.expect(!rejected.initial_focus_absent);
    try std.testing.expectEqualDeep(before, frame.boxes[0]);
    try std.testing.expectEqualDeep(before_result, frame.result);
    try std.testing.expectError(error.UnsupportedInitialFocusScope, buildWithPreferences(a, css ++ "<p></p>", body_fixture_options, .{ .initial_focus = .fresh_scripts_off }, null, null, &frame));
}

test "fixed HTML calendar attribute proof refuses live controls without replacing previous frame" {
    const rule = "[list]:not([type=date])::-webkit-calendar-picker-indicator{display:none!important}";
    const prefs: Preferences = .{ .scroll_behavior = .static_fixed_offset, .initial_pointer_outside = true, .initial_focus = .fresh_scripts_off };
    var frame: Frame = .{};
    var trace: Certification = .{};
    try buildWithPreferences(a, "<!doctype html><style>" ++ rule ++ "</style><p>Retained</p>", body_fixture_options, prefs, null, &trace, &frame);
    try std.testing.expectEqual(@as(usize, 1), trace.rules_requiring_attribute_name_absence);
    try std.testing.expectEqualStrings("Retained", frame.label(frame.boxes[0].geometry.id).?);
    trace = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, "<!doctype html><style>" ++ rule ++ "</style><input TYPE=text LIST=choices><datalist id=choices><option value=alpha></option></datalist>", body_fixture_options, prefs, null, &trace, &frame));
    try std.testing.expectEqual(@as(usize, 0), trace.rules_requiring_attribute_name_absence);
    try std.testing.expectEqualStrings("UnsupportedSelector", trace.blocked.?.reason);
    try std.testing.expectEqualStrings("Retained", frame.label(frame.boxes[0].geometry.id).?);
}

test "bounded CSS button appearance preserves paint and action across refusal" {
    const prefs: Preferences = .{ .scroll_behavior = .static_fixed_offset, .initial_pointer_outside = true, .initial_focus = .fresh_scripts_off, .body_geometry = .standards_block_fixture };
    const base = "<!doctype html><style>body{margin:0}button{display:block;width:32px;height:24px;margin:0;padding:0}" ++
        "button{background:blue;border:2px solid red;-webkit-appearance:button}</style>";
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, base ++ "<button type=button></button>", body_fixture_options, prefs, null, &receipt, &frame);
    const prior_id = frame.hit(4, 4).?;
    const prior_bg = frame.boxes[0].background_color;
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 255 }, prior_bg.?);
    for ([_][]const u8{
        base ++ "<button type=button>Native text</button>",
        base ++ "<button type=button autofocus></button>",
        "<!doctype html><style>button{display:block;width:32px;height:24px;-webkit-appearance:button}</style><button></button>",
    }) |unsafe| {
        receipt = .{};
        try std.testing.expectError(error.UnsupportedAuthorAppearanceScope, buildWithPreferences(a, unsafe, body_fixture_options, prefs, null, &receipt, &frame));
        try std.testing.expectEqual(prior_id, frame.hit(4, 4).?);
        try std.testing.expectEqual(prior_bg, frame.boxes[0].background_color);
    }
    receipt = .{};
    try buildWithPreferences(a, base ++ "<button type=button disabled></button>", body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(?u32, null), frame.hit(4, 4));
}

test "stock Chromium discards whole invalid Firefox pseudo selector lists, not forgiving members" {
    const profile: cascade.SelectorParseProfile = .chromium_158_linux_headless_stock;
    for ([_][]const u8{
        "::-moz-focus-inner",           "button::-MOZ-FOCUS-INNER",
        "button, ::-moz-focus-inner",   "::-moz-focus-inner, button",
        "button::/**/-moz-focus-inner", "button:/**/:-moz-focus-inner",
    }) |selector| {
        try std.testing.expect(cascade.definitelyMalformedSelectorListFor(selector, profile));
        try std.testing.expect(!cascade.definitelyMalformedSelectorList(selector));
    }
    for ([_][]const u8{
        "button:is(.survivor,::-moz-focus-inner)",
        "button:where(.survivor,::-moz-focus-inner)",
        "button[data-token=\"::-moz-focus-inner\"]",
        "button::-moz-focus-innerly",
        "button::-moz-focus-inneré",
        "button::before",
    }) |selector| try std.testing.expect(!cascade.definitelyMalformedSelectorListFor(selector, profile));

    const html = "<!doctype html><style>p{color:green}p,::-moz-focus-inner{color:red}</style><p>Unforgiving</p>";
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, html, test_options, .{ .reference_runtime = .chromium_158_linux_headless_stock }, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_discarded_invalid_selector);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 128, .b = 0 }, frame.boxes[0].color.?);
}

test "static form type absence cannot erase resize on a real subject or replace the frame on refusal" {
    const sheet = "<!doctype html><style>textarea,fieldset,legend{resize:vertical}p{color:red}</style>";
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithCertificate(a, sheet ++ "<p>Prior</p>", test_options, .no_preference, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_type_absence);
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    for ([_][]const u8{
        sheet ++ "<TEXTAREA>Live</TEXTAREA>",
        sheet ++ "<FIELDSET></FIELDSET>",
        sheet ++ "<FIELDSET><LEGEND>Live</LEGEND></FIELDSET>",
        sheet ++ "<svg><textarea></textarea></svg>",
        sheet ++ "<!-- <textarea> -->",
    }) |live| {
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithCertificate(a, live, test_options, .no_preference, null, &receipt, &frame));
        try std.testing.expectEqualStrings("UnsupportedProperty", receipt.blocked.?.reason);
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_type_absence);
        try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    }
}

test "stock fixed datetime field absence never waives a live host, portable mode or rollback" {
    const base = "<!doctype html><style>p{color:red}" ++
        "::-webkit-datetime-edit-day-field,::-webkit-datetime-edit-text{padding:0}</style>";
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, base ++ "<p>Prior</p>", body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_datetime_host_absence);
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    for ([_][]const u8{
        base ++ "<input type=date>",           base ++ "<input type=week>",           base ++ "<input TYPE='d&#97;te'>",
        base ++ "<input type=text type=date>", base ++ "<input type=text autofocus>",
    }) |live| {
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, live, body_fixture_options, prefs, null, &receipt, &frame));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_datetime_host_absence);
        try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    }
    var portable = prefs;
    portable.reference_runtime = .unspecified;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, base ++ "<p>Other</p>", body_fixture_options, portable, null, &receipt, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
}

test "stock static spin projection requires no reachable input host and keeps the last good frame" {
    const base = "<!doctype html><style>p{color:red}::-webkit-inner-spin-button{height:auto}</style>";
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, base ++ "<p>Prior</p>", body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_inner_spin_host_absence);
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    for ([_][]const u8{
        base ++ "<input type=number>",                                                             base ++ "<input type='n&#117;mber'>",
        base ++ "<input type=text type=number>",                                                   base ++ "<input type='unknown'>",
        base ++ "<input type=text autofocus>",                                                     base ++ "<input type=range>",
        "<!doctype html><style>::-webkit-inner-spin-button, p{height:auto}</style><p>Live</p>",    "<!doctype html><style>input::-webkit-inner-spin-button{height:auto}</style><input type=text>",
        "<!doctype html><style>::-webkit-inner-spin-button:hover{height:auto}</style><p>Live</p>", "<!doctype html><style>::-webkit-outer-spin-button{height:auto}</style><p>Live</p>",
    }) |live| {
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, live, body_fixture_options, prefs, null, &receipt, &frame));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_inner_spin_host_absence);
        try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    }
    var portable = prefs;
    portable.reference_runtime = .unspecified;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, base ++ "<p>Other</p>", body_fixture_options, portable, null, &receipt, &frame));
    var mutable_scope = prefs;
    mutable_scope.initial_focus = .unproved;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, base ++ "<p>Other</p>", body_fixture_options, mutable_scope, null, &receipt, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
}

test "stock static exact type=search absence respects the authored match and preserves last frame" {
    const rule = "[type=search]{-webkit-appearance:textfield;outline-offset:-2px}";
    const base = "<!doctype html><link rel=stylesheet href=local.css>";
    const Fixture = struct {
        fn load(_: *anyopaque, href: []const u8, room: usize) anyerror![]const u8 {
            if (!std.mem.eql(u8, href, "local.css")) return error.UnlistedFixture;
            const sheet = "p{color:red}" ++ rule;
            if (sheet.len > room) return error.StylesheetLimit;
            return sheet;
        }
    };
    var ctx: u8 = 0;
    const loader: StylesheetLoader = .{ .ctx = &ctx, .load = Fixture.load };
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, base ++ "<p>Prior</p>", body_fixture_options, prefs, loader, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_search_type_absence);
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    for ([_][]const u8{
        base ++ "<input type=search>",                                                            base ++ "<input type=SEARCH>",                                                            base ++ "<input type='se&#97;rch'>",
        base ++ "<div type=search></div>",                                                        base ++ "<input type=text type=search>",                                                  base ++ "<input type=text autofocus>",
        "<!doctype html><style>[type=search i]{-webkit-appearance:textfield}</style><p>Live</p>", "<!doctype html><style>[type=search] p{-webkit-appearance:textfield}</style><p>Live</p>",
    }) |live| {
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, live, body_fixture_options, prefs, loader, &receipt, &frame));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_search_type_absence);
        try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    }
    var portable = prefs;
    portable.reference_runtime = .unspecified;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, base ++ "<p>Other</p>", body_fixture_options, portable, loader, &receipt, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
}

test "stock projected search cancel part still refuses reachable source hosts" {
    const rule = "[type=search]::-webkit-search-cancel-button{cursor:pointer;filter:grayscale(1)}";
    const base = "<!doctype html><link rel=stylesheet href=local.css>";
    const Fixture = struct {
        fn load(_: *anyopaque, href: []const u8, room: usize) anyerror![]const u8 {
            if (!std.mem.eql(u8, href, "local.css")) return error.UnlistedFixture;
            const sheet = "p{color:red}" ++ rule;
            if (sheet.len > room) return error.StylesheetLimit;
            return sheet;
        }
    };
    var ctx: u8 = 0;
    const loader: StylesheetLoader = .{ .ctx = &ctx, .load = Fixture.load };
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, base ++ "<p>Prior</p>", body_fixture_options, prefs, loader, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_search_type_absence);
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    for ([_][]const u8{
        base ++ "<input type=search>",                                                            base ++ "<input type=SEARCH>",                                                            base ++ "<input type='se&#97;rch'>",
        base ++ "<div type=search></div>",                                                        base ++ "<input type=text type=search>",                                                  base ++ "<input type=text autofocus>",
        "<!doctype html><style>[type=search i]{-webkit-appearance:textfield}</style><p>Live</p>", "<!doctype html><style>[type=search] p{-webkit-appearance:textfield}</style><p>Live</p>",
    }) |live| {
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, live, body_fixture_options, prefs, loader, &receipt, &frame));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_search_type_absence);
        try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    }
    var portable = prefs;
    portable.reference_runtime = .unspecified;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, base ++ "<p>Other</p>", body_fixture_options, portable, loader, &receipt, &frame));
    try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
}

test "stock bare form parts require the matching typed host to be proven absent" {
    const base = "<!doctype html><link rel=stylesheet href=local.css>";
    const Fixture = struct {
        sheet: []const u8,
        fn load(ctx: *anyopaque, href: []const u8, room: usize) anyerror![]const u8 {
            if (!std.mem.eql(u8, href, "local.css")) return error.UnlistedFixture;
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (self.sheet.len > room) return error.StylesheetLimit;
            return self.sheet;
        }
    };
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    const cases = [_]struct { part: []const u8, live: []const u8, needs_search: bool = false }{
        .{ .part = "::-webkit-search-decoration", .live = "search", .needs_search = true },
        .{ .part = "::-webkit-color-swatch-wrapper", .live = "color" },
        .{ .part = "::-webkit-file-upload-button", .live = "file" },
        .{ .part = "::file-selector-button", .live = "file" },
    };
    inline for (cases) |row| {
        var fixture: Fixture = .{ .sheet = "p{color:red}" ++ row.part ++ "{-webkit-appearance:none}" };
        const loader: StylesheetLoader = .{ .ctx = &fixture, .load = Fixture.load };
        var frame: Frame = .{};
        var receipt: Certification = .{};
        try buildWithPreferences(a, base ++ "<p>Prior</p>", body_fixture_options, prefs, loader, &receipt, &frame);
        try std.testing.expectEqual(@as(usize, 1), if (row.needs_search) receipt.rules_requiring_search_type_absence else receipt.rules_requiring_file_or_color_host_absence);
        for ([_][]const u8{
            base ++ "<input type=" ++ row.live ++ ">",
            base ++ "<input type=text type=" ++ row.live ++ ">",
            base ++ "<input type='s&#101;arch'>",
            base ++ "<input type=text autofocus>",
            base ++ "<template shadowrootmode=open></template>",
        }) |live| {
            receipt = .{};
            try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, live, body_fixture_options, prefs, loader, &receipt, &frame));
            try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
        }
        var portable = prefs;
        portable.reference_runtime = .unspecified;
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, base ++ "<p>Portable</p>", body_fixture_options, portable, loader, &receipt, &frame));
        try std.testing.expectEqualStrings("Prior", frame.label(frame.boxes[0].geometry.id).?);
    }
}

test "fractional content witness binds actual authored action geometry and failed layout is atomic" {
    const prefix = "<!doctype html><html><head><style>body{margin:0}" ++
        "main{display:block;container-type:inline-size;width:";
    const suffix = ";height:55px;box-sizing:border-box;border:2px solid black;padding:0 4px}" ++
        "button{display:block;appearance:none;box-sizing:border-box;border:none;padding:0;margin:0;" ++
        "width:30px;height:20px;background:red}" ++
        "@container (width >= 100.25px){button{background:lime;width:55px}}";
    const tags = "</style></head><body><main><button type=button></button></main></body></html>";
    var prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .authored_container_generation = 51,
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, prefix ++ "112.1875px" ++ suffix ++ tags, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(u32, 6412), receipt.container_frame.?.used_inline_px64);
    try std.testing.expectEqual(@as(?u32, null), frame.hit(40, 4));
    const target = frame.hit(10, 4).?;

    prefs.authored_container_generation = 52;
    receipt = .{};
    try buildWithPreferences(a, prefix ++ "112.34375px" ++ suffix ++ tags, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(u32, 6422), receipt.container_frame.?.used_inline_px64);
    try std.testing.expectEqual(@as(?u32, target), frame.hit(40, 4));

    prefs.authored_container_generation = 53;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedAuthorAppearanceScope, buildWithPreferences(a, prefix ++ "112.1875px" ++ suffix ++
        "button{width:50%}" ++ tags, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expect(receipt.container_frame == null);
    try std.testing.expectEqual(@as(?u32, target), frame.hit(40, 4));
    try std.testing.expectEqual(@as(u32, 52), frame.certification.?.container_frame.?.generation);
}

test "size hosts resolve the same cqh declarations independently through the complete frame" {
    const prefix = "<!doctype html><meta charset=utf-8><style>body{margin:0}" ++
        ".size{container-type:size;width:100px}.half{height:50cqh;background:green}";
    const boxes = "</style><div class=size style='height:20px'><div class=half></div></div>" ++
        "<div class=size style='height:40px'><div class=half></div></div>";
    var prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .authored_container_generation = 51,
    };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, prefix ++ boxes, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 4), frame.result.boxes_written);
    try std.testing.expectEqual(@as(u32, 10), frame.boxes[1].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[3].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[3].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 51), frame.certification.?.container_frame.?.generation);

    prefs.authored_container_generation = 52;
    receipt = .{};
    // A late unresolved unit (outside every host) may not publish either
    // the earlier tentative boxes or the new generation.
    try std.testing.expectError(error.UnprovenContainerFrame, buildWithPreferences(a, prefix ++ boxes ++
        "<div class=half></div>", body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expect(receipt.container_frame == null);
    try std.testing.expectEqual(@as(u32, 51), frame.certification.?.container_frame.?.generation);
    try std.testing.expectEqual(@as(u32, 20), frame.boxes[3].geometry.rect.height);
}

test "size host witness reads post-border and bound-clamped content height" {
    const border: layout.Insets = .{ .top = 2, .bottom = 3, .left = 7, .right = 11 };
    var block: layout.Block = .{
        .id = 1,
        .text = "",
        .content_height = 120,
        .padding = .{ .top = 17, .bottom = 18, .left = 9, .right = 10 },
        .border_edges = border,
        .box_sizing = .border_box,
        .min_height = .{ .px = 110 },
        .max_height = .{ .px = 100 },
    };
    try std.testing.expectEqual(stages.BlockMeasurement{ .content_px = 70, .border_box_px = 110 }, try measureDefiniteContainerBlock(block));
    block.box_sizing = .content_box;
    try std.testing.expectEqual(stages.BlockMeasurement{ .content_px = 110, .border_box_px = 150 }, try measureDefiniteContainerBlock(block));
    block.content_height = null;
    try std.testing.expectError(error.UnprovenContainerFrame, measureDefiniteContainerBlock(block));
}

test "passive capture preserves the unquoted anchor query separator without broadening general syntax" {
    const html = "<a href=https://example.test/path?form=example></a>";
    var storage: [4]cascade.Attribute = undefined;
    var decoded: [128]u8 = undefined;
    var buffer: AttributeBuffer = .{ .storage = &storage, .decoded = &decoded };
    try std.testing.expectError(error.UnsupportedAttributeSyntax, opening(html, html[1..2], &buffer));
    buffer.stock_unquoted_anchor_href = true;
    const parsed = try opening(html, html[1..2], &buffer);
    try std.testing.expectEqualStrings("https://example.test/path?form=example", parsed.attrs.href.?);
    const other = "<link href=/theme.css?variant=light>";
    try std.testing.expectError(error.UnsupportedAttributeSyntax, opening(other, other[1..5], &buffer));
}

test "fixed captured stock image interpolation projection retains real declarations" {
    const raw = "embed,img,object,video{-ms-interpolation-mode:bicubic;height:auto;max-width:100%}";
    var stock = raw.*;
    const projection = try projectStockInitialSheet(&stock, true);
    try std.testing.expectEqual(@as(usize, 1), projection.ms_interpolation);
    const declaration = "-ms-interpolation-mode:bicubic";
    const at = std.mem.indexOf(u8, raw, declaration).?;
    try std.testing.expect(std.mem.allEqual(u8, stock[at..][0..declaration.len], ' '));
    try std.testing.expectEqualStrings(raw[0..at], stock[0..at]);
    try std.testing.expectEqualStrings(raw[at + declaration.len ..], stock[at + declaration.len ..]);
    var legacy = raw.*;
    try std.testing.expectEqual(@as(usize, 0), (try projectStockInitialSheet(&legacy, false)).ms_interpolation);
    try std.testing.expectEqualStrings(raw, &legacy);
    const unknown = "img{-ms-interpolation-mode:unknown;image-rendering:pixelated}";
    var kept = unknown.*;
    try std.testing.expectEqual(@as(usize, 0), (try projectStockInitialSheet(&kept, true)).ms_interpolation);
    try std.testing.expectEqualStrings(unknown, &kept);
}

test "fixed capture stock Linux exact font smoothing declarations only" {
    const authored = "body{font-weight:500;-moz-osx-font-smoothing:grayscale;-webkit-font-smoothing:antialiased;color:black}";
    var stock = authored.*;
    const counts = try projectStockInitialSheet(&stock, true);
    try std.testing.expectEqual(@as(usize, 1), counts.osx_smoothing);
    try std.testing.expectEqual(@as(usize, 1), counts.linux_webkit_smoothing);
    try std.testing.expect(std.mem.startsWith(u8, &stock, "body{font-weight:500;"));
    try std.testing.expect(std.mem.endsWith(u8, &stock, ";color:black}"));
    var generic = authored.*;
    try std.testing.expectEqual(@as(usize, 0), (try projectStockInitialSheet(&generic, false)).linux_webkit_smoothing);
    try std.testing.expectEqualStrings(authored, &generic);
    const alternate = "body{-webkit-font-smoothing:none;-moz-osx-font-smoothing:auto;color:black}";
    var alternate_copy = alternate.*;
    try std.testing.expectEqual(@as(usize, 0), (try projectStockInitialSheet(&alternate_copy, true)).linux_webkit_smoothing);
    try std.testing.expectEqualStrings(alternate, &alternate_copy);
}

test "fixed stock projects only the exact obsolete Mozilla box sizing declaration" {
    const css = "p{box-sizing:content-box!important;-moz-box-sizing:border-box;-webkit-box-sizing:border-box}q{-moz-box-sizing:content-box}b{-moz-box-sizing:border-box!important}";
    var ordinary = css.*;
    try std.testing.expectEqual(@as(usize, 0), (try projectStockInitialSheet(&ordinary, false)).moz_box_sizing);
    try std.testing.expectEqualStrings(css, &ordinary);
    var pinned = css.*;
    try std.testing.expectEqual(@as(usize, 1), (try projectStockInitialSheet(&pinned, true)).moz_box_sizing);
    const old = "-moz-box-sizing:border-box";
    const at = std.mem.indexOf(u8, css, old).?;
    try std.testing.expectEqualStrings(css[0..at], pinned[0..at]);
    try std.testing.expect(std.mem.allEqual(u8, pinned[at..][0..old.len], ' '));
    try std.testing.expectEqualStrings(css[at + old.len ..], pinned[at + old.len ..]);
}

test "fixed author painted single select contributes one chosen label and one flow box" {
    const base = "<!doctype html><style>" ++
        "html,body{margin:0;padding:0}" ++
        "select{display:block;appearance:none;width:100px;box-sizing:border-box;border:2px solid black;padding:8px;color:white;background:green;font-size:16px;line-height:20px;margin:0}" ++
        "#after{display:block;width:100px;height:20px;background:red}" ++
        "</style>";
    const suffix = "<div id=after></div>";
    const Case = struct { html: []const u8, label: []const u8 };
    const variations = [_]Case{
        .{ .html = "<select><option>A</option><option selected>B</option></select>", .label = "B" },
        .{ .html = "<select><option disabled>A</option><option>B</option></select>", .label = "B" },
        .{ .html = "<select><option selected>A</option><option selected>C</option></select>", .label = "C" },
        .{ .html = "<select><option label=E>A</option><option>B</option></select>", .label = "E" },
        .{ .html = "<select size=1><option selected disabled>F</option><option>B</option></select>", .label = "F" },
    };
    var prefs = body_fixture_preferences;
    prefs.reference_runtime = .chromium_158_linux_headless_stock;
    prefs.initial_focus = .fresh_scripts_off;
    prefs.initial_pointer_outside = true;
    prefs.scroll_behavior = .static_fixed_offset;
    prefs.text_metrics = .{ .ctx = &test_face_context, .resolve = mixedWeightFixture };
    var frame: Frame = .{};
    var receipt: Certification = .{};
    for (variations) |row| {
        const source = try std.mem.concat(a, u8, &.{ base, row.html, suffix });
        defer a.free(source);
        receipt = .{};
        try buildWithPreferences(a, source, body_fixture_options, prefs, null, &receipt, &frame);
        try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
        try std.testing.expectEqualStrings(row.label, frame.labels[0..frame.used]);
        try std.testing.expectEqual(@as(u32, 40), frame.boxes[0].geometry.rect.height);
        try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);
        try std.testing.expect(!frame.boxes[0].geometry.actionable);
    }
    for ([_][]const u8{
        "<select multiple><option selected>A</option></select>",
        "<select size=2><option>A</option></select>",
        "<select><optgroup label=K><option>A</option></optgroup></select>",
    }) |unsupported| {
        const source = try std.mem.concat(a, u8, &.{ base, unsupported, suffix });
        defer a.free(source);
        receipt = .{};
        try std.testing.expectError(error.UnsupportedClosedSelectOptions, buildWithPreferences(a, source, body_fixture_options, prefs, null, &receipt, &frame));
        try std.testing.expectEqualStrings("F", frame.labels[0..frame.used]);
    }
}

test "substituted ASCII outlines are byte keyed and cannot rewrite the label" {
    const allocator = std.testing.allocator;
    const frame = try allocator.create(Frame);
    defer allocator.destroy(frame);
    frame.* = .{};
    frame.used = 6;
    @memcpy(frame.labels[0..6], "a4 6 9");
    frame.spans[0] = .{ .start = 0, .len = 6 };
    try frame.appendAsciiSubstitution(0, 547);
    try frame.appendAsciiSubstitution(1, 1354);
    try frame.appendAsciiSubstitution(3, 1355);
    try frame.appendAsciiSubstitution(5, 1356);
    try std.testing.expectEqual(@as(?u16, 547), frame.asciiGlyphSubstitute(0, 0));
    try std.testing.expectEqual(@as(?u16, 1356), frame.asciiGlyphSubstitute(0, 5));
    try std.testing.expectEqual(@as(?u16, null), frame.asciiGlyphSubstitute(0, 4));
    try std.testing.expectEqualStrings("a4 6 9", frame.labels[0..6]);
    try std.testing.expectError(error.UnsupportedFontFeatureScope, frame.appendAsciiSubstitution(5, 123));
    try std.testing.expectError(error.UnsupportedFontFeatureScope, frame.appendAsciiSubstitution(7, 123));
}

test "stock touch callout projection blanks only the exact audited inline spelling" {
    var input = "width:48px;-webkit-touch-callout:none;height:48px;-webkit-touch-callout:var(--x);background:green".*;
    try std.testing.expectEqual(@as(usize, 1), try projectStockTouchCalloutBody(&input));
    try std.testing.expectEqualStrings("width:48px;                          ;height:48px;-webkit-touch-callout:var(--x);background:green", &input);
    // Exactly the first two out-of-profile inline declarations in
    // the archived React input, after known portable styles.
    try std.testing.expectError(error.UnsupportedProperty, cascade.checkArchiveInline("-webkit-touch-callout:none"));
    var archived_first = "-webkit-touch-callout:none".*;
    try std.testing.expectEqual(@as(usize, 1), try projectStockTouchCalloutBody(&archived_first));
    try cascade.checkArchiveInline(&archived_first);
    // The containment property is now typed independently.
    try cascade.checkArchiveInline("contain:content");
}

test "initial visibility selects real near layout and far intrinsic fallback without stale siblings" {
    var prefs = body_fixture_preferences;
    prefs.reference_runtime = .chromium_158_linux_headless_stock;
    prefs.scroll_behavior = .static_fixed_offset;
    prefs.initial_pointer_outside = true;
    prefs.initial_focus = .fresh_scripts_off;
    prefs.text_metrics = test_metrics_provider;
    const html =
        "<!doctype html><html><head><style>html,body,div{margin:0;padding:0}div{width:100px}</style></head>" ++
        "<body><div style='height:500px;background:red'></div>" ++
        "<div style='content-visibility:auto;contain-intrinsic-height:auto 23px;background:green'><div style='height:77px;background:red'></div></div>" ++
        "<div style='content-visibility:auto;contain-intrinsic-height:auto none;background:green'><div style='height:77px;background:red'></div></div>" ++
        "<div style='height:10px;background:blue'></div></body></html>";
    var out: Frame = .{};
    var receipt: Certification = .{};
    var opt = body_fixture_options;
    opt.height = 180;
    try buildWithPreferences(a, html, opt, prefs, null, &receipt, &out);
    try std.testing.expectEqual(@as(usize, 6), out.result.boxes_written);
    try std.testing.expectEqual(@as(u32, 23), out.boxes[1].geometry.rect.height);
    try std.testing.expect(out.boxes[2].geometry.visible == null);
    try std.testing.expectEqual(@as(u32, 0), out.boxes[3].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 523), out.boxes[5].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 533), out.result.document_height);
    opt.height = 260;
    try buildWithPreferences(a, html, opt, prefs, null, &receipt, &out);
    try std.testing.expectEqual(@as(u32, 77), out.boxes[1].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 77), out.boxes[3].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 654), out.boxes[5].geometry.rect.y);
    opt.height = 200; // y=500 meets the exact viewport relevance edge.
    try std.testing.expectError(error.UnsupportedContentVisibilityProximity, buildWithPreferences(a, html, opt, prefs, null, &receipt, &out));
    try std.testing.expectEqual(@as(u32, 654), out.boxes[5].geometry.rect.y);
}

test "marker ancestry witness preserves real and encoded possible list origins" {
    const alloc = std.testing.allocator;
    const shape: cascade.MarkerAncestry = .{ .class = "prose", .list = "ol" };
    for ([_]struct { html: []const u8, possible: bool }{
        .{ .html = "<main class=prose><ol><li>Live</li></ol></main>", .possible = true },
        .{ .html = "<main class=pr&#111;se><ol><li>Possible</li></ol></main>", .possible = true },
        .{ .html = "<main class=prose><ul><li>Wrong list</li></ul></main><ol><li>Wrong ancestor</li></ol>", .possible = false },
        .{ .html = "<main class=prose><ol></ol><li>Not nested</li></main>", .possible = false },
        .{ .html = "<main><ol class=prose><li>Class only on the candidate list</li></ol></main>", .possible = false },
    }) |control| {
        const doc = try dom.parse(alloc, control.html, .{});
        defer doc.deinit(alloc);
        const indexes = try alloc.alloc(NodeInfo, doc.nodes.len);
        defer alloc.free(indexes);
        const previous = try alloc.alloc(?usize, doc.nodes.len);
        defer alloc.free(previous);
        var attrs: [64]cascade.Attribute = undefined;
        var decoded: [512]u8 = undefined;
        var buffer: AttributeBuffer = .{ .storage = &attrs, .decoded = &decoded };
        try indexElements(control.html, null, doc, indexes, &buffer, previous, .none, false, null, false);
        const index: Presence = .{ .nodes = indexes, .source = control.html, .archive_marker_topology = doc, .tags = .{} };
        try std.testing.expectEqual(control.possible, Presence.markerAncestryPossible(&index, shape.class, shape.list));
    }
}

test "authenticated class decoding preserves ampersand tokens and real class absence" {
    const Decode = struct {
        fn attr(raw: []const u8, in_attribute: bool, buf: *[8]u8) ?CharacterReference {
            if (!in_attribute) return null;
            if (std.mem.startsWith(u8, raw, "&amp;")) {
                buf[0] = '&';
                return .{ .consumed = 5, .utf8_len = 1 };
            }
            if (std.mem.startsWith(u8, raw, "&#32;")) {
                buf[0] = ' ';
                return .{ .consumed = 5, .utf8_len = 1 };
            }
            return null;
        }
    };
    var bytes: [128]u8 = undefined;
    var storage: [8]cascade.Attribute = undefined;
    var buffer: AttributeBuffer = .{ .storage = &storage, .decoded = &bytes, .authenticated_class_reference = Decode.attr };
    const decoded = try buffer.decode("not-[x_&amp;]:block&#32;real", true);
    try std.testing.expectEqualStrings("not-[x_&]:block real", decoded);
    const alloc = std.testing.allocator;
    var index: Presence = .{ .nodes = &.{}, .source = "", .tags = .{} };
    defer index.classes.deinit(alloc);
    var tokens = std.mem.tokenizeScalar(u8, decoded, ' ');
    while (tokens.next()) |token| try Presence.add(alloc, &index.classes, &index.classes_unknown, token, true);
    try std.testing.expect(Presence.contains(&index, .class, "not-[x_&]:block"));
    try std.testing.expect(Presence.contains(&index, .class, "real"));
    try std.testing.expect(!Presence.contains(&index, .class, "@container/main"));
    try Presence.add(alloc, &index.classes, &index.classes_unknown, "ambiguous&not-decoded", false);
    try std.testing.expect(Presence.contains(&index, .class, "@container/main"));
}

test "authenticated timeline-free archive preserves native initial paint with real transition declarations" {
    const base = "<!doctype html><link rel=stylesheet href=/fixture.css><div></div>";
    const Fixture = struct {
        const target = "html,body{margin:0}div{width:32px;height:32px;background:#ff2200";
        const input = [3][]const u8{
            target ++ "}",
            target ++ ";--dur:1s;transition-property:color,background-color,opacity,display,pointer-events;transition-duration:var(--missing,var(--dur));transition-timing-function:var(--ease,ease-out);transition-delay:6s}",
            target ++ ";--dur:1s;transition-property:opacity;transition-duration:var(--dur);transition-delay:6s}@starting-style{div{opacity:.25}}",
        };
        fn load(raw: *anyopaque, key: []const u8, room: usize) anyerror![]const u8 {
            const selected: *const usize = @ptrCast(@alignCast(raw));
            if (!std.mem.eql(u8, key, "/fixture.css")) return error.UnlistedFixture;
            if (input[selected.*].len > room) return error.StylesheetLimit;
            return input[selected.*];
        }
        fn prepare(raw: *anyopaque, html: []const u8, sheets: []const []const u8) bool {
            const selected: *const usize = @ptrCast(@alignCast(raw));
            return std.mem.eql(u8, html, base) and sheets.len == 1 and std.mem.eql(u8, sheets[0], input[selected.*]);
        }
        fn enroll(_: *anyopaque, _: []const u8) bool {
            return false;
        }
        fn complete(_: *anyopaque) bool {
            return true;
        }
    };
    var fixture: usize = 0;
    const loader: StylesheetLoader = .{ .ctx = &fixture, .load = Fixture.load };
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .capture_sheet_budget = true,
        .capture_faces = .{ .ctx = &fixture, .prepare = Fixture.prepare, .enroll = Fixture.enroll, .complete = Fixture.complete },
    };
    const control = try a.create(Frame);
    defer a.destroy(control);
    const retained = try a.create(Frame);
    defer a.destroy(retained);
    control.* = .{};
    retained.* = .{};
    var baseline: Certification = .{};
    var result: Certification = .{};
    try buildWithPreferences(a, base, body_fixture_options, prefs, loader, &baseline, control);
    fixture = 1;
    try buildWithPreferences(a, base, body_fixture_options, prefs, loader, &result, retained);
    try std.testing.expectEqual(@as(usize, 4), result.initial_transition_declarations);
    try std.testing.expectEqual(@as(usize, 0), baseline.initial_transition_declarations);
    try std.testing.expectEqual(control.result.boxes_written, retained.result.boxes_written);
    for (control.boxes[0..control.result.boxes_written], retained.boxes[0..retained.result.boxes_written]) |before, after| {
        try std.testing.expectEqualDeep(before.geometry, after.geometry);
        try std.testing.expectEqualDeep(before.background_color, after.background_color);
    }
    var unsafe: Certification = .{};
    fixture = 2;
    try std.testing.expectError(error.UnsupportedAtRule, buildWithPreferences(a, base, body_fixture_options, prefs, loader, &unsafe, retained));
    var unauthenticated = prefs;
    unauthenticated.capture_faces = null;
    fixture = 1;
    try std.testing.expectError(error.UncertifiedStylesheet, buildWithPreferences(a, base, body_fixture_options, unauthenticated, loader, &unsafe, retained));
}

test "fresh fragmentless target witness does not attach to uncertain navigation or refresh" {
    const css = "<!doctype html><html><head><style>html,body{margin:0}.tile{width:30px;height:20px;background:red}" ++
        ".tile:target{background:blue}.tile:not(:target){background:lime}</style>";
    const tail = "</head><body><div class=tile id=an-existing-fragment></div></body></html>";
    const initial: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .fragmentless_initial_snapshot = true,
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    var receipt: Certification = .{};
    var frame: Frame = .{};
    try buildWithPreferences(a, css ++ tail, body_fixture_options, initial, null, &receipt, &frame);
    const before = frame.result;
    receipt = .{};
    var unknown = initial;
    unknown.fragmentless_initial_snapshot = false;
    try std.testing.expectError(error.UnsupportedSelector, buildWithPreferences(a, css ++ tail, body_fixture_options, unknown, null, &receipt, &frame));
    try std.testing.expectEqualDeep(before, frame.result);
    receipt = .{};
    try std.testing.expectError(error.UnsupportedSelector, buildWithPreferences(a, css ++ "<meta HTTP-EQUIV=refresh content='0;url=#an-existing-fragment'>" ++ tail, body_fixture_options, initial, null, &receipt, &frame));
    try std.testing.expectEqualDeep(before, frame.result);
}

test "only proved direct flex and out-of-flow legacy inline-blocks blockify" {
    const start = "<!doctype html><html><head><style>html,body{margin:0}div,span{margin:0}" ++
        ".row{display:flex;width:80px;height:36px;align-items:baseline}.item{flex:none;width:27px;height:18px;background:red}" ++
        ".abs{position:absolute;top:44px;left:13px;width:21px;height:10px;background:blue}";
    const end = "</style></head><body><div class=row><span class=item></span><div class=item></div></div>" ++
        "<span class=abs></span></body></html>";
    var receipt: Certification = .{};
    var block: Frame = .{};
    var candidate: Frame = .{};
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture };
    try buildWithPreferences(a, start ++ ".item,.abs{display:block}" ++ end, body_fixture_options, prefs, null, &receipt, &block);
    receipt = .{};
    try buildWithPreferences(a, start ++ ".item,.abs{display:inline-block}" ++ end, body_fixture_options, prefs, null, &receipt, &candidate);
    try std.testing.expectEqualDeep(block.result, candidate.result);
    try std.testing.expectEqual(@as(usize, 4), candidate.result.boxes_written);
    for (block.boxes[0..block.result.boxes_written], candidate.boxes[0..candidate.result.boxes_written]) |want, got| {
        try std.testing.expectEqualDeep(want.geometry, got.geometry);
        try std.testing.expectEqual(want.background_color, got.background_color);
    }
    for ([_]layout.Rect{
        .{ .x = 0, .y = 0, .width = 27, .height = 18 },
        .{ .x = 27, .y = 0, .width = 27, .height = 18 },
        .{ .x = 13, .y = 44, .width = 21, .height = 10 },
    }, candidate.boxes[1..4]) |expected, box| try std.testing.expectEqual(expected, box.geometry.rect);
    receipt = .{};
    const prior = candidate.result;
    try std.testing.expectError(error.UnsupportedDisplay, buildWithPreferences(a, start ++ ".inline{display:inline-block;width:21px;height:10px}</style></head><body><span class=inline></span></body></html>", body_fixture_options, prefs, null, &receipt, &candidate));
    try std.testing.expectEqualDeep(prior, candidate.result);
}

test "ordinary atomic inline-block cohort wraps at real line width and publishes painted members" {
    const start = "<!doctype html><html><head><style>html,body{margin:0}" ++
        "#run{width:61px;font-family:'Owned Fixture';font-weight:700;font-size:12px;line-height:20px}" ++
        "span{display:inline-block;width:30px;height:20px;background:red}" ++
        "span.tall{height:30px;background:blue}#after{width:12px;height:10px;background:green}";
    const end = "</style></head><body><div id=run><span></span> <span class=tall></span> <span></span></div>" ++
        "<div id=after></div></body></html>";
    var receipt: Certification = .{};
    var frame: Frame = .{};
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture, .text_metrics = test_metrics_provider };
    try buildWithPreferences(a, start ++ end, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 5), frame.result.boxes_written);
    const parent = frame.boxes[0].geometry.rect;
    try std.testing.expectEqual(@as(u32, 61), parent.width);
    try std.testing.expectEqual(parent.height, frame.boxes[1].geometry.rect.y);
    for (frame.boxes[2..5]) |member| {
        try std.testing.expect(member.background_color != null and !member.geometry.actionable);
        try std.testing.expect(member.geometry.rect.y + member.geometry.rect.height <= parent.height);
    }
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[2].geometry.rect.x);
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[3].geometry.rect.x);
    try std.testing.expectEqual(@as(u32, 91), parent.height);
    for ([_]u32{ 0, 27, 64 }, frame.boxes[2..5]) |y, box| try std.testing.expectEqual(y, box.geometry.rect.y);
    const prior = frame.result;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedDisplay, buildWithPreferences(a, start ++ "span.tall{vertical-align:bottom}" ++ end, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(prior, frame.result);
}

fn inlineChildBaselineFace(_: *const anyopaque, req: FontRequest) ?FaceMetrics {
    const family = if (req.family) |value| value.at(0) orelse return null else return null;
    if (family != .name) return null;
    if (std.mem.eql(u8, family.name, "Ahem") and req.allow_ahem) {
        if (req.font_px == 10)
            return .{ .face_id = 3, .tight_cell_ink = true, .ascent_64 = 512, .descent_64 = 128, .normal_line_height = 10, .advances_64 = @splat(10 * 64) };
        if (req.font_px == 12)
            return .{ .face_id = 3, .tight_cell_ink = true, .ascent_64 = 614, .descent_64 = 154, .normal_line_height = 12, .advances_64 = @splat(12 * 64) };
        return null;
    }
    if (req.font_px != 12 or !std.mem.eql(u8, family.name, "Atomic Fixture")) return null;
    return .{ .face_id = 1, .ordinary_cell_ink = true, .ordinary_cell_extents_64 = .{ .above = 576, .below = 128 }, .ascent_64 = 640, .descent_64 = 192, .normal_line_height = 14, .advances_64 = @splat(7 * 64) };
}

fn inlineChildBaselineShape(raw: *const anyopaque, req: FontRequest, out: []PositionedAsciiGlyph) ?FaceMetrics {
    var face = inlineChildBaselineFace(raw, req) orelse return null;
    var pen: u32 = 0;
    for (req.text, out) |c, *g| {
        const advance = face.advance(c);
        g.* = .{ .layout_advance_64 = advance, .draw_pen_65536 = pen * 1024 };
        pen += advance;
    }
    if (req.measure_positioned_inline_ink) face.positioned_inline_ink = .{ .above = 576, .below = 128, .right = pen / 1024 };
    return face;
}
const atomic_inline_test_provider: TextMetricsProvider = .{ .ctx = &test_face_context, .resolve = inlineChildBaselineFace, .position_local_ascii = inlineChildBaselineShape };

test "atomic child style baseline publishes the real text line and preserves the retained frame" {
    const start = "<!doctype html><html><head><style>html,body{margin:0}" ++
        "#run{width:70px;font-family:'Atomic Fixture';font-size:12px;line-height:20px}" ++
        "span{display:inline-block;width:28px;height:18px;background:red}" ++
        "span.tall{height:30px;background:blue}#after{width:12px;height:10px;background:green}";
    const end = "</style></head><body><div id=run><span class=tall>MM</span> <span></span></div>" ++
        "<div id=after></div></body></html>";
    var receipt: Certification = .{};
    var frame: Frame = .{};
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture, .text_metrics = atomic_inline_test_provider };
    try buildWithPreferences(a, start ++ end, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 4), frame.result.boxes_written);
    try std.testing.expectEqual(@as(usize, 1), frame.result.lines_written);
    try std.testing.expectEqual(@as(u32, 35), frame.boxes[0].geometry.rect.height);
    try std.testing.expectEqual(@as(u32, 35), frame.boxes[1].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 5), frame.boxes[2].geometry.rect.y);
    try std.testing.expectEqual(@as(u32, 0), frame.boxes[3].geometry.rect.y);
    try std.testing.expectEqual(@as(i64, 18 * 64), frame.lines[0].font.?.baseline_64);
    try std.testing.expectEqualStrings("MM", frame.label(frame.boxes[2].geometry.id).?);
    const before = frame.result;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedFloatScope, buildWithPreferences(a, start ++ ".tall{overflow:hidden}" ++ end, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(before, frame.result);
}

test "atomic child style baseline is last actual native Ahem line, not its first or margin edge" {
    const sheet = try cascade.parse("span{font-family:'Ahem';font-size:10px;line-height:16px}");
    const style = try sheet.compute(.{ .tag = "span" });
    var cs: cascade.Computed = .{ .font_px = 10, .style = style };
    var staged: AtomicInlineStage.ChildText = .{};
    const last = try staged.measure("AA AA AA", 7, 30, 52, cs, atomic_inline_test_provider, true);
    try std.testing.expectEqual(@as(usize, 3), staged.num_lines);
    try std.testing.expectEqual(@as(?u32, 43 * 64), last);
    try std.testing.expectEqual(@as(usize, 6), staged.lines[2].byte_start);
    try std.testing.expectError(error.UnsupportedAtomicInlineScope, staged.measure("AA AA AA", 7, 30, 44, cs, atomic_inline_test_provider, true));
    cs.font_px = 12;
    try std.testing.expectError(error.UnsupportedAtomicInlineScope, staged.measure("AA AA AA", 7, 30, 52, cs, atomic_inline_test_provider, true));
}

test "atomic child style baseline insets text and boxes inside a bordered fixed parent" {
    const start = "<!doctype html><html><head><style>html,body{margin:0}" ++
        "#run{width:70px;height:40px;border:1px solid black;font-family:'Atomic Fixture';font-size:12px;line-height:20px}" ++
        "span{display:inline-block;width:28px;height:18px;background:red}" ++
        "span.tall{height:30px;background:blue}#after{width:12px;height:10px;background:green}";
    const end = "</style></head><body><div id=run><span class=tall>MM</span> <span></span></div>" ++
        "<div id=after></div></body></html>";
    var receipt: Certification = .{};
    var frame: Frame = .{};
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture, .text_metrics = atomic_inline_test_provider };
    try buildWithPreferences(a, start ++ end, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 1), frame.result.lines_written);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 0, .width = 72, .height = 42 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqual(@as(u32, 42), frame.boxes[1].geometry.rect.y);
    try std.testing.expectEqual(layout.Rect{ .x = 1, .y = 6, .width = 28, .height = 30 }, frame.boxes[2].geometry.rect);
    try std.testing.expectEqual(layout.Rect{ .x = 36, .y = 1, .width = 28, .height = 18 }, frame.boxes[3].geometry.rect);
    try std.testing.expectEqual(@as(i64, 19 * 64), frame.lines[0].font.?.baseline_64);
    try std.testing.expectEqual(@as(u32, 64), frame.lines[0].font.?.x_64);
    const previous = frame.result;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedDisplay, buildWithPreferences(a, start ++ "#run{height:20px}" ++ end, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(previous, frame.result);
}

test "explicit zero horizontal margin shorthand preserves atomic inline flow" {
    const css = "<!doctype html><html><head><style>html,body{margin:0}" ++
        "#run{width:70px;line-height:20px;font-family:'Atomic Fixture';font-size:12px}" ++
        "span{display:inline-block;width:28px;height:18px;background:red}";
    const body = "</style></head><body><div id=run><span></span> <span></span></div></body></html>";
    var receipt: Certification = .{};
    var frame: Frame = .{};
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture, .text_metrics = atomic_inline_test_provider };
    try buildWithPreferences(a, css ++ "#run{margin:3px 0}" ++ body, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 3, .width = 70, .height = 25 }, frame.boxes[0].geometry.rect);
    const prior = frame.result;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedDisplay, buildWithPreferences(a, css ++ "#run{margin:3px 1px}" ++ body, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(prior, frame.result);
}

test "nested viewport fixed group lays out real flex descendants outside normal flow" {
    const source = "<!doctype html><html><head><style>html,body{margin:0}" ++
        "#host{isolation:isolate;display:block;height:0}#wrapper{display:block;height:0}#bar{position:fixed;left:0;right:0;top:0;z-index:10;background:red}" ++
        "#row{display:flex;height:20px}#tile{width:16px;height:10px;background:blue}#spacer{height:55px}" ++
        "#tail{height:15px;background:green}</style></head><body><div id=host><div id=wrapper>" ++
        "<div id=bar><div id=row><div id=tile></div></div></div></div></div>" ++
        "<div id=spacer></div><div id=tail></div></body></html>";
    var prefs = body_fixture_preferences;
    prefs.reference_runtime = .chromium_158_linux_headless_stock;
    prefs.initial_focus = .fresh_scripts_off;
    prefs.initial_pointer_outside = true;
    prefs.scroll_behavior = .static_fixed_offset;
    var receipt: Certification = .{};
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(u32, 70), frame.result.document_height);
    var found_red = false;
    var found_blue = false;
    var found_green = false;
    for (frame.boxes[0..frame.result.boxes_written]) |box| {
        if (box.background_color) |c| {
            if (c.r == 255 and c.g == 0 and c.b == 0) {
                found_red = true;
                try std.testing.expectEqual(@as(u32, 20), box.geometry.rect.height);
                try std.testing.expectEqual(@as(i64, 21), box.paint_order);
            } else if (c.r == 0 and c.g == 0 and c.b == 255) {
                found_blue = true;
                try std.testing.expectEqual(@as(u32, 16), box.geometry.rect.width);
                try std.testing.expectEqual(@as(i64, 21), box.paint_order);
            } else if (c.r == 0 and c.g == 128 and c.b == 0) {
                found_green = true;
                try std.testing.expectEqual(@as(u32, 55), box.geometry.rect.y);
                try std.testing.expectEqual(@as(i64, 0), box.paint_order);
            }
        }
    }
    try std.testing.expect(found_red and found_blue and found_green);
}

test "authored opaque isolate contains nested positive foreground behind outside z index" {
    const source = "<!doctype html><style>body{margin:0}" ++
        "#group{position:relative;isolation:isolate;width:80px;height:50px;background:white}" ++
        "#far{position:absolute;z-index:10;left:5px;top:5px;width:35px;height:28px;background:blue}" ++
        "#near{position:absolute;z-index:2;left:10px;top:10px;width:18px;height:18px;background:red}" ++
        "</style><div id=group><div id=far></div></div><div id=near></div>";
    var prefs = body_fixture_preferences;
    prefs.scroll_behavior = .static_fixed_offset;
    prefs.initial_pointer_outside = true;
    prefs.initial_focus = .fresh_scripts_off;
    prefs.reference_runtime = .chromium_158_linux_headless_stock;
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, source, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    try std.testing.expect(frame.boxes[0].paint_order < frame.boxes[1].paint_order);
    try std.testing.expect(frame.boxes[1].paint_order < frame.boxes[2].paint_order);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 10, .y = 10, .width = 18, .height = 18 }, frame.boxes[2].geometry.rect);
}

const WrappedCaptureCanary = struct {
    const font: FaceMetrics = .{
        .face_id = 71,
        .ascent_64 = 12 * 64,
        .descent_64 = 4 * 64,
        .normal_line_height = 16,
        .advances_64 = @splat(7 * 64),
    };
    fn resolve(_: *const anyopaque, _: FontRequest) ?FaceMetrics {
        return font;
    }
    fn position(context: *const anyopaque, request: FontRequest, out: []PositionedAsciiGlyph) ?FaceMetrics {
        const changes: *const bool = @ptrCast(@alignCast(context));
        if (out.len != request.text.len) return null;
        for (out, 0..) |*slot, i| slot.* = .{
            .layout_advance_64 = 7 * 64,
            .draw_pen_65536 = @intCast(i * 7 * 65536),
        };
        if (changes.* and std.mem.eql(u8, request.text, "us")) out[1].draw_pen_65536 += 1;
        return font;
    }
    fn load(_: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
        const css = "html,body{margin:0}p{width:37px;margin:0;font-size:16px;line-height:20px}#after{height:3px}";
        if (!std.mem.eql(u8, href, "local.css") or css.len > remaining) return error.UnlistedFixture;
        return css;
    }
};

test "wrapped capture Frame installs second-line pens at its own origin" {
    var altered = false;
    const prefs: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .scroll_behavior = .static_fixed_offset,
        .capture_sheet_budget = true,
        .text_metrics = .{
            .ctx = &altered,
            .resolve = WrappedCaptureCanary.resolve,
            .position_ascii = WrappedCaptureCanary.position,
        },
    };
    const html = "<!doctype html><html lang=en><head><link rel=stylesheet href=local.css></head><body><p>About us</p><div id=after></div></body></html>";
    const loader: StylesheetLoader = .{ .ctx = &altered, .load = WrappedCaptureCanary.load };
    const frame = try a.create(Frame);
    defer a.destroy(frame);
    frame.* = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, html, body_fixture_options, prefs, loader, &receipt, frame);
    try std.testing.expectEqual(@as(usize, 2), frame.result.lines_written);
    const second = frame.lines[1];
    try std.testing.expectEqualStrings("us", frame.labels[frame.spans[0].start + second.byte_start .. frame.spans[0].start + second.byte_end]);
    const origin = frame.spans[0].start + second.byte_start;
    try std.testing.expectEqual(second.font.?.x_64, frame.glyph_origins_64[origin]);
    try std.testing.expectEqual(second.font.?.x_64 + 7 * 64, frame.glyph_origins_64[origin + 1]);
    try std.testing.expectEqual(@as(u16, 0), frame.glyph_draw_sub64[origin]);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);

    altered = true;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedCapturedAsciiWrapping, buildWithPreferences(a, html, body_fixture_options, prefs, loader, &receipt, frame));
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);
    try std.testing.expectEqual(second.font.?.x_64 + 7 * 64, frame.glyph_origins_64[origin + 1]);
}

test "wrapped capture witness refuses unjustified provenance and omitted text" {
    var altered = false;
    const provider: TextMetricsProvider = .{
        .ctx = &altered,
        .resolve = WrappedCaptureCanary.resolve,
        .position_ascii = WrappedCaptureCanary.position,
    };
    const request: FontRequest = .{ .family = null, .text = "About us", .font_px = 16 };
    var positions: [8]PositionedAsciiGlyph = undefined;
    _ = WrappedCaptureCanary.position(&altered, request, &positions) orelse unreachable;
    var lines = [_]layout.Line{
        .{ .node_id = 1, .byte_start = 0, .byte_end = 5, .rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 }, .font = .{ .face_id = 71, .font_px = 16, .baseline_64 = 0, .x_64 = 0, .advance_64 = 35 * 64 } },
        .{ .node_id = 1, .byte_start = 6, .byte_end = 8, .rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 }, .font = .{ .face_id = 71, .font_px = 16, .baseline_64 = 0, .x_64 = 0, .advance_64 = 14 * 64 } },
    };
    try proveCapturedAsciiWrap(provider, request, &positions, &lines, 71);
    lines[1].font.?.justification_slots = 1;
    try std.testing.expectError(error.UnsupportedCapturedAsciiWrapping, proveCapturedAsciiWrap(provider, request, &positions, &lines, 71));
    lines[1].font.?.justification_slots = 0;
    lines[1].byte_start = 7;
    try std.testing.expectError(error.UnsupportedCapturedAsciiWrapping, proveCapturedAsciiWrap(provider, request, &positions, &lines, 71));
}

test "proved absolute inline cohort uses static content block start and positive margin" {
    var frame: Frame = .{};
    var receipt: Certification = .{};
    const cfg: Preferences = .{ .body_geometry = .standards_block_fixture };
    const source = "<!doctype html><html><head><style>html,body{margin:0}#p{position:relative;border:3px solid black;padding:7px;height:45px;width:100px}span{display:inline-block;position:absolute;left:15px;width:20px;height:30px;margin:4px 0 6px;background:red}</style></head><body><div id=p>";
    const tail = "<span></span><span style='left:70px'></span></div></body></html>";
    try buildWithPreferences(a, source ++ tail, body_fixture_options, cfg, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 3), frame.result.boxes_written);
    try std.testing.expectEqual(layout.Rect{ .x = 18, .y = 14, .width = 20, .height = 30 }, frame.boxes[1].geometry.rect);
    try std.testing.expectEqual(layout.Rect{ .x = 73, .y = 14, .width = 20, .height = 30 }, frame.boxes[2].geometry.rect);
    const before = frame.result;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedPositionStaticInset, buildWithPreferences(a, source ++ "<div style='height:15px'></div>" ++ tail, body_fixture_options, cfg, null, &receipt, &frame));
    try std.testing.expectEqualDeep(before, frame.result);
}

test "nested absolute legacy inline-block keeps explicit positioned geometry in its real owner" {
    var frame: Frame = .{};
    var receipt: Certification = .{};
    const cfg: Preferences = .{ .body_geometry = .standards_block_fixture };
    const css = "<!doctype html><html><head><style>html,body{margin:0}div{position:relative;border:3px solid black;padding:7px;height:45px;width:100px}span{display:inline-block;position:absolute;left:15px;top:5px;width:20px;height:30px;margin:4px 0 6px;background:red}";
    const html = "</style></head><body><div><span></span></div></body></html>";
    try buildWithPreferences(a, css ++ html, body_fixture_options, cfg, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
    try std.testing.expectEqual(layout.Rect{ .x = 18, .y = 12, .width = 20, .height = 30 }, frame.boxes[1].geometry.rect);
    const before = frame.result;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedPositionStaticInset, buildWithPreferences(a, css ++ "span{left:auto;top:auto}" ++ html, body_fixture_options, cfg, null, &receipt, &frame));
    try std.testing.expectEqualDeep(before, frame.result);
}

test "wrapped capture keeps unshifted relative box glyphs and rejects unproved shifted or stacked shaping" {
    // The provider does not support a fallback metrics-only route: successful
    // paint proves the relative box genuinely used shaped captured positions.
    const Fixture = struct {
        const Mode = enum { static, zero, shifted, stacked };
        fn unavailable(_: *const anyopaque, _: FontRequest) ?FaceMetrics {
            return null;
        }
        fn position(_: *const anyopaque, request: FontRequest, out: []PositionedAsciiGlyph) ?FaceMetrics {
            const exact = false;
            return WrappedCaptureCanary.position(&exact, request, out);
        }
        fn load(raw: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
            const mode: *const Mode = @ptrCast(@alignCast(raw));
            const common = "html,body{margin:0}p{width:37px;margin:0;font-size:16px;line-height:20px}#after{height:3px}";
            const css = switch (mode.*) {
                .static => common,
                .zero => common ++ "p{position:relative;top:0;left:0;right:auto;bottom:auto}",
                .shifted => common ++ "p{position:relative;top:1px}",
                .stacked => common ++ "p{position:relative;top:0;z-index:1}",
            };
            if (!std.mem.eql(u8, href, "local.css") or css.len > remaining) return error.UnlistedFixture;
            return css;
        }
    };
    var mode: Fixture.Mode = .static;
    const prefs: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .scroll_behavior = .static_fixed_offset,
        .capture_sheet_budget = true,
        .text_metrics = .{
            .ctx = &mode,
            .resolve = Fixture.unavailable,
            .position_ascii = Fixture.position,
        },
    };
    const loader: StylesheetLoader = .{ .ctx = &mode, .load = Fixture.load };
    const html = "<!doctype html><html lang=en><head><link rel=stylesheet href=local.css></head><body><p>About us</p><div id=after></div></body></html>";
    const frame = try a.create(Frame);
    defer a.destroy(frame);
    frame.* = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, html, body_fixture_options, prefs, loader, &receipt, frame);
    const before = frame.lines[1];
    mode = .zero;
    receipt = .{};
    try buildWithPreferences(a, html, body_fixture_options, prefs, loader, &receipt, frame);
    try std.testing.expectEqualDeep(before, frame.lines[1]);
    const absolute = frame.spans[0].start + before.byte_start;
    try std.testing.expectEqual(before.font.?.x_64, frame.glyph_origins_64[absolute]);
    for ([_]Fixture.Mode{ .shifted, .stacked }) |unsupported| {
        mode = unsupported;
        receipt = .{};
        if (buildWithPreferences(a, html, body_fixture_options, prefs, loader, &receipt, frame))
            return error.TestUnexpectedResult
        else |_| {}
        try std.testing.expectEqualDeep(before, frame.lines[1]);
        try std.testing.expectEqual(before.font.?.x_64, frame.glyph_origins_64[absolute]);
    }
}

test "stock absolute SVG ornament follows real negative containing-block insets" {
    const source = "<!doctype html><style>body{margin:0}#owner{position:relative;left:10px;top:12px;width:40px;height:24px}" ++
        "#ornament{position:absolute;display:block;right:-2px;bottom:-2px;fill:#7dd3fc}</style>" ++
        "<div id=owner><svg id=ornament width=5 height=5 viewBox='0 0 5 5'><path d='M2 0h1v2h2v1h-2v2h-1v-2h-2v-1h2z'/></svg></div>";
    var prefs = body_fixture_preferences;
    prefs.scroll_behavior = .static_fixed_offset;
    prefs.initial_pointer_outside = true;
    prefs.initial_focus = .fresh_scripts_off;
    prefs.reference_runtime = .chromium_158_linux_headless_stock;
    var receipt: Certification = .{};
    var frame: Frame = .{};
    try buildWithPreferences(a, source, body_fixture_options, prefs, null, &receipt, &frame);
    try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 10, .y = 12, .width = 40, .height = 24 }, frame.boxes[0].geometry.rect);
    try std.testing.expectEqualDeep(layout.Rect{ .x = 47, .y = 33, .width = 5, .height = 5 }, frame.boxes[1].geometry.rect);
    try std.testing.expect(frame.svg_graphics[1] != null and !frame.boxes[1].geometry.actionable);
    try std.testing.expectEqualStrings("M2 0h1v2h2v1h-2v2h-1v-2h-2v-1h2z", frame.svgPathData(frame.svg_paths[frame.svg_graphics[1].?.start]));
    const previous = frame.result;
    prefs.initial_pointer_outside = false;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedInitialFocusScope, buildWithPreferences(a, source, body_fixture_options, prefs, null, &receipt, &frame));
    try std.testing.expectEqualDeep(previous, frame.result);
}

test "wrapped capture full percentage uses measured body width rather than viewport width" {
    const Fixture = struct {
        fn load(raw: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
            const altered: *const bool = @ptrCast(@alignCast(raw));
            const base = "html,body{margin:0}body{width:53px}p{margin:0;font-size:16px;line-height:20px;position:relative;left:0}#after{height:3px}";
            const css = if (altered.*) base ++ "p{width:99%}" else base ++ "p{width:100%}";
            if (!std.mem.eql(u8, href, "local.css") or css.len > remaining) return error.UnlistedFixture;
            return css;
        }
        fn unavailable(_: *const anyopaque, _: FontRequest) ?FaceMetrics {
            return null;
        }
        fn position(_: *const anyopaque, request: FontRequest, out: []PositionedAsciiGlyph) ?FaceMetrics {
            const exact = false;
            return WrappedCaptureCanary.position(&exact, request, out);
        }
    };
    var altered = false;
    const prefs: Preferences = .{
        .body_geometry = .standards_block_fixture, .reference_runtime = .chromium_158_linux_headless_stock,
        .initial_pointer_outside = true, .initial_focus = .fresh_scripts_off, .scroll_behavior = .static_fixed_offset,
        .capture_sheet_budget = true, .text_metrics = .{ .ctx = &altered, .resolve = Fixture.unavailable, .position_ascii = Fixture.position },
    };
    const loader: StylesheetLoader = .{ .ctx = &altered, .load = Fixture.load };
    const html = "<!doctype html><html lang=en><head><link rel=stylesheet href=local.css></head><body><p>About us</p><div id=after></div></body></html>";
    const frame = try a.create(Frame); defer a.destroy(frame); frame.* = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, html, body_fixture_options, prefs, loader, &receipt, frame);
    try std.testing.expectEqual(@as(u32, 53), frame.boxes[0].geometry.rect.width);
    try std.testing.expectEqual(@as(usize, 2), frame.result.lines_written);
    try std.testing.expectEqual(@as(u32, 40), frame.boxes[1].geometry.rect.y);
    const before = frame.lines[1];
    altered = true; receipt = .{};
    if (buildWithPreferences(a, html, body_fixture_options, prefs, loader, &receipt, frame))
        return error.TestUnexpectedResult
    else |_| {}
    try std.testing.expectEqualDeep(before, frame.lines[1]);
}


test "quiet linked transition projection is length-preserving and does not hide live timeline metadata" {
    const source = "div{transition:color .15s ease-in-out;transition-delay:1s;animation-timeline:scroll();transition-duration:var(--clock);color:red}";
    var css = source[0..].*;
    try std.testing.expectEqual(@as(usize,2),(try projectQuietPaintMetadataSheet(&css)).transitions);
    for ([_][]const u8{ "animation-timeline:scroll()", "transition-duration:var(--clock)", "color:red" }) |kept| {
        const at = std.mem.indexOf(u8,source,kept).?;
        try std.testing.expectEqualStrings(kept,css[at..][0..kept.len]);
    }
}


test "positive definite float inline spans blockify into the native shared exclusions" {
    const start = "<!doctype html><html><head><style>html,body{margin:0}main{width:100px;height:60px;padding:2px;border:3px solid black}" ++
        "span{float:left;width:40px;height:10px;margin:3px;background:red}span:last-child{background:blue}";
    const end = "</style></head><body><main><span></span><span></span><span></span></main></body></html>";
    var trace: Certification = .{};
    var frame: Frame = .{};
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture, .text_metrics = test_metrics_provider };
    try buildWithPreferences(a, start ++ end, body_fixture_options, prefs, null, &trace, &frame);
    try std.testing.expectEqual(@as(usize, 4), frame.result.boxes_written);
    for ([_]layout.Rect{
        .{ .x = 8, .y = 8, .width = 40, .height = 10 },
        .{ .x = 54, .y = 8, .width = 40, .height = 10 },
        .{ .x = 8, .y = 24, .width = 40, .height = 10 },
    }, frame.boxes[1..4]) |expected, box| try std.testing.expectEqual(expected, box.geometry.rect);
    const prior = frame.result;
    trace = .{};
    try std.testing.expectError(error.UnsupportedFloatScope, buildWithPreferences(a, start ++ "span{width:auto}" ++ end, body_fixture_options, prefs, null, &trace, &frame));
    try std.testing.expectEqualDeep(prior, frame.result);
}


test "quiet pinned CSS drops only the invalid legacy sticky token" {
    const source = "div{position:sticky;position:-webkit-sticky!important;top:0;position:var(--dynamic)}";
    var css = source[0..].*;
    const quiet = try projectQuietPaintMetadataSheet(&css);
    try std.testing.expectEqual(@as(usize, 1), quiet.invalid_legacy_position);
    try std.testing.expectEqual(@as(usize, 0), quiet.transitions);
    for ([_][]const u8{ "position:sticky", "top:0", "position:var(--dynamic)" }) |kept| {
        const i = std.mem.indexOf(u8, source, kept).?;
        try std.testing.expectEqualStrings(kept, css[i..][0..kept.len]);
    }
}


test "stock metadata projection retains real table-responsive overflow and unproved grammar" {
    const original = ".responsive{overflow-x:auto;-webkit-overflow-scrolling:touch;-webkit-overflow-scrolling:var(--mode);scroll-behavior:auto}";
    var candidate = original[0..].*;
    const receipt = try projectQuietPaintMetadataSheet(&candidate);
    try std.testing.expectEqual(@as(usize, 1), receipt.unregistered_scroll_physics);
    for ([_][]const u8{ "overflow-x:auto", "-webkit-overflow-scrolling:var(--mode)", "scroll-behavior:auto" }) |kept| {
        const at = std.mem.indexOf(u8, original, kept).?;
        try std.testing.expectEqualStrings(kept, candidate[at..][0..kept.len]);
    }
}


test "quiet form projection only ignores the audited Gecko literal" {
    const source = "input{-webkit-appearance:none;-moz-appearance:none;appearance:none;background-clip:padding-box}" ++
        "select{-moz-appearance:var(--a);-moz-appearance:none!important;-moz-appearance:auto}";
    var candidate = source[0..].*;
    const receipt = try projectQuietPaintMetadataSheet(&candidate);
    try std.testing.expectEqual(@as(usize, 1), receipt.unregistered_gecko_appearance);
    try std.testing.expectEqual(@as(usize, 0), receipt.unregistered_scroll_physics);
    try std.testing.expectEqual(@as(usize, 0), receipt.invalid_legacy_position);
    const dropped = "none;-moz-appearance:none;appearance:none";
    const start = std.mem.indexOf(u8, source, dropped).? + "none;".len;
    const end = start + "-moz-appearance:none".len;
    try std.testing.expectEqualStrings(source[0..start], candidate[0..start]);
    for (candidate[start..end]) |byte| try std.testing.expectEqual(@as(u8, ' '), byte);
    try std.testing.expectEqualStrings(source[end..], candidate[end..]);
}


test "quiet projection keeps live selection and aliases without assuming absent selection" {
    const source = "p{-webkit-user-select:none;-moz-user-select:none;user-select:none}" ++
        "p{-moz-user-select:var(--mode);-moz-user-select:none!important;-moz-user-select:auto}";
    var candidate = source[0..].*;
    const receipt = try projectQuietPaintMetadataSheet(&candidate);
    try std.testing.expectEqual(@as(usize, 1), receipt.unregistered_gecko_selection);
    try std.testing.expectEqual(@as(usize, 0), receipt.unregistered_gecko_appearance);
    const start = std.mem.indexOf(u8, source, "-moz-user-select:none").?;
    const end = start + "-moz-user-select:none".len;
    try std.testing.expectEqualStrings(source[0..start], candidate[0..start]);
    for (candidate[start..end]) |byte| try std.testing.expectEqual(@as(u8, ' '), byte);
    try std.testing.expectEqualStrings(source[end..], candidate[end..]);
}

test "actual selection declarations require explicit paint absence and known literal grammar" {
    const source = "p{-webkit-user-select:none;user-select:none;user-select:text}" ++
        "input{-webkit-user-select:none!important;user-select:var(--select)}";
    var unknown = source[0..].*;
    const unaudited = try projectQuietPaintMetadataSheetWithSelection(&unknown, false);
    try std.testing.expectEqual(@as(usize, 0), unaudited.known_selection_declarations);
    try std.testing.expectEqualStrings(source, &unknown);

    var fresh = source[0..].*;
    const receipt = try projectQuietPaintMetadataSheetWithSelection(&fresh, true);
    try std.testing.expectEqual(@as(usize, 2), receipt.known_selection_declarations);
    try std.testing.expectEqual(@as(usize, 0), receipt.unregistered_gecko_selection);
    const actual = "-webkit-user-select:none;user-select:none;";
    const start = std.mem.indexOf(u8, source, actual).?;
    const end = start + actual.len;
    try std.testing.expectEqualStrings(source[0..start], fresh[0..start]);
    for (source[start..end], fresh[start..end]) |raw, byte| {
        try std.testing.expectEqual(if (raw == ';') @as(u8, ';') else ' ', byte);
    }
    try std.testing.expectEqualStrings(source[end..], fresh[end..]);
}

test "quiet linked placeholder scope keeps its live generated paint refusal" {
    const Fixture = struct {
        fn load(_: *anyopaque, path: []const u8, remaining: usize) anyerror![]const u8 {
            const css = "body{margin:0}.collapse{display:none}.paint{width:10px;height:5px;background:blue}input::placeholder{color:red}";
            if (!std.mem.eql(u8, path, "fixture.css") or remaining < css.len) return error.UnlistedFixture;
            return css;
        }
    };
    const start = "<!doctype html><html><head><link rel=stylesheet href=fixture.css></head><body>";
    const end = "<div class=paint></div></body></html>";
    const hidden = start ++ "<div class=collapse><input type=text placeholder=Search></div>" ++ end;
    const visible = start ++ "<div><input type=text placeholder=Search></div>" ++ end;
    var fixture: u8 = 0;
    const loader: StylesheetLoader = .{ .ctx = &fixture, .load = Fixture.load };
    var witness: ProgrammaticDocumentProof = .{
        .source_sha256 = undefined,
        .document = .immutable,
        .pointer = .outside,
        .focus = .absent,
    };
    std.crypto.hash.sha2.Sha256.hash(hidden, &witness.source_sha256, .{});
    var prefs: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .plain_root_programmatic = true,
        .scroll_behavior = .static_fixed_offset,
        .programmatic_document = witness,
    };
    const frame = try a.create(Frame);
    defer a.destroy(frame);
    frame.* = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, hidden, body_fixture_options, prefs, loader, &receipt, frame);
    try std.testing.expectEqual(@as(usize,1),frame.result.boxes_written);
    const old = frame.result;
    prefs.programmatic_document.?.focus = .unknown;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedPlaceholderScope, buildWithPreferences(a, hidden, body_fixture_options, prefs, loader, &receipt, frame));
    prefs.programmatic_document.?.focus = .absent;
    prefs.programmatic_document.?.pointer = .unknown;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedPlaceholderScope, buildWithPreferences(a, hidden, body_fixture_options, prefs, loader, &receipt, frame));
    prefs.programmatic_document.?.pointer = .outside;
    receipt = .{};
    try std.testing.expectError(error.UnsupportedProgrammaticRootOrigin, buildWithPreferences(a, visible, body_fixture_options, prefs, loader, &receipt, frame));
    std.crypto.hash.sha2.Sha256.hash(visible, &prefs.programmatic_document.?.source_sha256, .{});
    receipt = .{};
    try std.testing.expectError(error.UnsupportedVisiblePlaceholder, buildWithPreferences(a, visible, body_fixture_options, prefs, loader, &receipt, frame));
    try std.testing.expectEqualDeep(old, frame.result);
}

test "owned static flex levels carry directly owned titles as indivisible paint groups" {
    const dom_doc = try dom.parse(a, "<main><section><div><a>North</a></div><div><a>South</a></div></section><p>Later</p></main>", .{});
    defer dom_doc.deinit(a);
    const seed: Plan = .{ .id = 0, .color = null, .block = false, .disabled = false, .white_space = .normal, .style = .{} };
    var plans: [10]Plan = @splat(seed);
    for (&plans, 0..) |*plan, i| plan.id = @intCast(i + 1);
    plans[1].owned_intrinsic_inner = true;
    plans[0].style.position = .relative; // position-auto no-inset ancestor is not a context
    for ([_]usize{ 2, 5 }, [_]i32{ 4, 2 }) |item, level| {
        plans[item].flex_item = true;
        plans[item].admitted_flex_owner = 1;
        plans[item].owned_flex_stack = true;
        plans[item].style.z_index = .{ .level = level };
        plans[item + 1].flow_parent = item;
        plans[item + 1].owned_relative_title = true;
        plans[item + 1].style.position = .relative;
        plans[item + 2].admitted_flex_owner = item + 1;
        plans[item + 2].flex_item = true;
    }
    var places: [plans.len]positioned.Placement = undefined;
    for (plans, &places) |plan, *place| {
        place.* = positioned.Placement.fromStyle(plan.style, null);
        if (plan.owned_relative_title) place.position = .static;
    }
    var ranks: [layout.max_blocks]?i64 = @splat(null);
    try buildOwnedFlexStack(&plans, &places, dom_doc, &ranks);
    try std.testing.expectEqualDeep([_]?i64{ null, null, 9, 9, 9, 5, 5, 5, null, null }, ranks[0..plans.len].*);
    ranks = @splat(null);
    places[4].position = .absolute;
    try std.testing.expectError(error.UnsupportedPositionScope, buildOwnedFlexStack(&plans, &places, dom_doc, &ranks));
    ranks = @splat(null);
    places[4].position = .static;
    plans[0].style.top = .{ .px = 3 };
    try std.testing.expectError(error.UnsupportedPositionScope, buildOwnedFlexStack(&plans, &places, dom_doc, &ranks));
    plans[0].style.top = null;
    ranks = @splat(null);
    places[8].position = .relative;
    try std.testing.expectError(error.UnsupportedPositionScope, buildOwnedFlexStack(&plans, &places, dom_doc, &ranks));
    ranks = @splat(null);
    places[8].position = .static;
    plans[4].admitted_flex_owner = null; // non-flow subtree cannot evade the DOM ownership check
    try std.testing.expectError(error.UnsupportedPositionScope, buildOwnedFlexStack(&plans, &places, dom_doc, &ranks));
}
test "inert legacy flex leaf retains its real node and rejects interactive or painted variants" {
    const before = "<!doctype html><html><head><style>body{margin:0}main{display:flex;align-items:flex-start}" ++
        ".a,.b{width:20px;height:16px;flex-shrink:0}.a{background:red}.b{background:blue}.probe{display:inline-block;width:100px}" ++
        "</style></head><body><main><div class=a></div>";
    const after = "<div class=b></div></main></body></html>";
    const source = before ++ "<blink class=probe></blink>" ++ after;
    var prefs = body_fixture_preferences;
    prefs.scroll_behavior = .static_fixed_offset;
    prefs.initial_pointer_outside = true;
    prefs.initial_focus = .fresh_scripts_off;
    prefs.reference_runtime = .chromium_158_linux_headless_stock;
    var opt = body_fixture_options;
    opt.width = 200;
    var frame: Frame = .{};
    var receipt: Certification = .{};
    try buildWithPreferences(a, source, opt, prefs, null, &receipt, &frame);
    const original = try dom.parse(a, source, .{});
    defer original.deinit(a);
    var found = false;
    for (frame.boxes[0..frame.result.boxes_written]) |box| {
        if (box.source_node == 0 or !dom.eq(original.nodes[box.source_node - 1].value, "blink")) continue;
        try std.testing.expect(!box.geometry.actionable and !box.control and !box.disabled);
        try std.testing.expectEqual(layout.Rect{ .x = 20, .y = 0, .width = 100, .height = 0 }, box.geometry.rect);
        found = true;
    }
    try std.testing.expect(found);
    const prior = frame;
    for ([_][]const u8{
        "<blink class=probe tabindex=0></blink>",
        "<blink class=probe onclick='void(0)'></blink>",
        "<blink class=probe><span>Text</span></blink>",
        "<blink class=probe style='width:70px'></blink>",
    }) |bad| {
        const modified = try std.fmt.allocPrint(a, "{s}{s}{s}", .{ before, bad, after });
        defer a.free(modified);
        try std.testing.expectError(error.UnsupportedDisplay, buildWithPreferences(a, modified, opt, prefs, null, &receipt, &frame));
        try std.testing.expectEqualDeep(prior.boxes[0..prior.result.boxes_written], frame.boxes[0..frame.result.boxes_written]);
    }
}
