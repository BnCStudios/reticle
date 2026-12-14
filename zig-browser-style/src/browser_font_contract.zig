//! Shared read-only font measurement and capture handshake. This contract
//! grants no shaping, fallback, archive attestation or synthetic face by
//! itself: optional callbacks and caller evidence preserve those decisions.
const std = @import("std");
pub const StockApostrophe = @import("stock_typographic_apostrophe.zig");
pub const OrdinaryOutlineRun = @import("ordinary_outline_run.zig");
// Single module owner for the shaping repertoire shared with the backend.
pub const LatinRuns = @import("latin_runs.zig");
const cascade = @import("cascade");
const layout = @import("layout");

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
    // Actual authored policy; placement providers must prove the resulting
    // real face and cannot replace unsupported synthesis with a fake glyph.
    synthesis: ?cascade.FontSynthesis.Context = null,
    measure_clip_ink: bool = false,
    measure_outline_run_ink: bool = false,
    measure_positioned_inline_ink: bool = false,
    measure_nominal_vertical_ink: bool = false,
};
/// Existing certified typography paths consume upright/normal-caps only.
pub fn uprightSynthesis(style: *const cascade.Style) ?cascade.FontSynthesis.Context {
    return if (style.authoredSynthesis()) |policy| .{ .policy = policy } else null;
}
pub const PositionedAsciiGlyph = struct {
    layout_advance_64: u32,
    draw_pen_65536: u32,
    substitute_glyph: u16 = 0,
};
pub const CapturedGlyphCluster = struct {
    byte_start: u16,
    byte_len: u8,
    glyph_id: u16,
    layout_advance_64: u32,
    draw_pen_65536: u32,
};
pub const CapturedLatinRun = struct {
    cluster_count: u16,
    width_64: u32,
    face: FaceMetrics,
};
pub const CommandBadgeGlyph = struct {
    face: FaceMetrics,
    glyph_id: u16,
    advance_64: u32,
    /// Signed source glyph bounds relative to the initial pen and baseline:
    /// left, top, right, bottom in downward viewport coordinates.
    ink_64: [4]i32,
};
pub const MeasuredArchiveProse = struct { width: u32, face: FaceMetrics };

pub const TextMetricsProvider = struct {
    ctx: *const anyopaque,
    resolve: *const fn (*const anyopaque, FontRequest) ?FaceMetrics,
    position_command_badge: ?*const fn (*const anyopaque, FontRequest) ?CommandBadgeGlyph = null,
    /// Explicit host-default upright face for one contained passive
    /// navigation line. Never a generic CSS family or fallback policy.
    position_passive_default_serif: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// Host-only ordinary Chromium 158 default upright Serif; independent
    /// of the existing passive navigation lease and all downloaded fonts.
    ordinary_stock_default_serif: bool = false,
    ahem_x_height_64: ?*const fn (*const anyopaque, ?cascade.FontFamily.Computed, f64, f64) ?u32 = null,
    font_zero_advance_64: ?*const fn (*const anyopaque, ?cascade.FontFamily.Computed, f64, f64) ?u32 = null,
    position_ascii: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    position_tracked_mono_digits: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    position_decimal_label: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    position_card_single_ascii: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// Explicit pinned local English/ASCII consumer only; must establish
    /// one complete run with default shaping features and no wrap or fallback.
    position_local_ascii: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// A complete ordinary isolated Cyrl owner only. The provider verifies
    /// the pinned face, all possible language paths, and the actual glyph.
    resolve_isolated_cyrillic: ?*const fn (*const anyopaque, FontRequest) ?FaceMetrics = null,
    /// Code token shaping admits verified common-script ASCII and can
    /// attest no pair adjustment across actual inline color boundaries.
    position_local_code_ascii: ?*const fn (*const anyopaque, FontRequest, []const u16, []PositionedAsciiGlyph) ?FaceMetrics = null,
    position_table_ascii: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// Pinned stock whole single-line Latin/ASCII run with an actual NBSP
    /// glyph, no soft wrap, synthesis, folding or fallback.
    position_single_nbsp: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// One scalar slot per UTF-8 character, with a genuine font glyph on
    /// every admitted typographic apostrophe or an isolated period.
    position_latin_prose: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// One complete default Latin run from a verified downloaded, static
    /// face. Retains source byte spans for ligatures and scalar punctuation.
    position_captured_latin_clusters: ?*const fn (*const anyopaque, FontRequest, []CapturedGlyphCluster) ?CapturedLatinRun = null,
    /// Authenticates stock React face independently from an actual U+2019 run.
    position_archive_latin_prose: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    position_archive_placeholder_ink: ?*const fn (*const anyopaque, FontRequest, []PositionedAsciiGlyph) ?FaceMetrics = null,
    /// Whether sizing may separate the primary strut from a styled prefix.
    punctuation_fallback: bool = false,
    /// Source-owned UA emphasis measurement from the authenticated React
    /// static stock runtime. Width and face metrics alone, never glyph ink.
    measure_archive_regular_ligatures: ?*const fn (*const anyopaque, FontRequest) ?MeasuredArchiveProse = null,
    measure_archive_emphasis: ?*const fn (*const anyopaque, FontRequest) ?MeasuredArchiveProse = null,
    /// Authenticated geometry-only source run with real NBSP/typographic
    /// apostrophe cmap IDs and native regular-face substitutions/GPOS.
    measure_archive_nonbreaking_prose: ?*const fn (*const anyopaque, FontRequest) ?MeasuredArchiveProse = null,
    /// Conservative enrolled-face head vertical support, physical px64.
    /// Not alignment, concealment, or substitute glyph positions.
    archive_ink_vertical_support: ?*const fn (*const anyopaque, u32, f64) ?[2]u32 = null,
    archive_pre_fragment_inline_64: ?*const fn (*const anyopaque, FontRequest) ?u32 = null,
    archive_pre_inline_upper: ?*const fn (*const anyopaque, FontRequest) ?u32 = null,
    /// Same archived used face and shaping context, measuring only. No
    /// routable face ID or glyph-paint capability is conveyed by either.
    measure_tailwind_ua_italic: ?*const fn (*const anyopaque, FontRequest) ?MeasuredArchiveProse = null,
    measure_tailwind_pre: ?*const fn (*const anyopaque, FontRequest) ?MeasuredArchiveProse = null,
};

pub const CaptureFaceSink = struct {
    ctx: *anyopaque,
    enroll: *const fn (*anyopaque, []const u8) bool,
    prepare: ?*const fn (*anyopaque, []const u8, []const []const u8) bool = null,
    complete: ?*const fn (*anyopaque) bool = null,
    broad_class_inventory: bool = false,
    /// The authenticated stock host may attest the exact immutable Tailwind
    /// transcript after prepare/enroll/complete, not from a CSS class match.
    exact_tailwind_plan_source: ?*const fn (*anyopaque) bool = null,
    /// Compiler-side admission only, after the exact completed roster.
    /// Active style, slant, caps, synthetic faces and fallback remain
    /// independent used-request questions for the backend.
    proved_literal_upright_synthesis: ?*const fn (*anyopaque) bool = null,
};

test {
    _ = OrdinaryOutlineRun;
}

test "a basic request grants no extra font or ink capabilities" {
    const request: FontRequest = .{ .family = null, .text = "Basic", .font_px = 16 };
    try std.testing.expectEqual(@as(f64, 400), request.weight);
    try std.testing.expect(request.features.isNormal());
    try std.testing.expectEqual(cascade.FontLigatures.normal, request.ligatures);
    try std.testing.expectEqual(@as(f64, 0), request.letter_spacing_px);
    try std.testing.expect(!request.allow_latin and request.punctuation == null and !request.allow_punctuation_fallback and !request.allow_ahem);
    try std.testing.expect(!request.measure_clip_ink and !request.measure_outline_run_ink and !request.measure_positioned_inline_ink and !request.measure_nominal_vertical_ink);

    const Refuse = struct {
        fn resolve(_: *const anyopaque, _: FontRequest) ?FaceMetrics {
            return null;
        }

        fn enroll(_: *anyopaque, _: []const u8) bool {
            return false;
        }
    };
    var context: u8 = 0;
    const provider: TextMetricsProvider = .{ .ctx = &context, .resolve = Refuse.resolve };
    try std.testing.expect(provider.resolve(provider.ctx, request) == null);
    try std.testing.expect(provider.position_ascii == null and provider.position_local_ascii == null and provider.position_latin_prose == null);
    try std.testing.expect(!provider.punctuation_fallback);
    const capture: CaptureFaceSink = .{ .ctx = &context, .enroll = Refuse.enroll };
    try std.testing.expect(!capture.enroll(capture.ctx, "unverified"));
    try std.testing.expect(capture.prepare == null and capture.complete == null);
    try std.testing.expect(!capture.broad_class_inventory and capture.exact_tailwind_plan_source == null);
}
