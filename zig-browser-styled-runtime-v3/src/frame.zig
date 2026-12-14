const owned_rounded_inset = @import("owned_rounded_inset.zig");
const interrupted_badge = @import("interrupted_badge_paint.zig");
const svg_viewport_geometry = @import("svg_viewport_geometry.zig");
const backdrop_witness = @import("backdrop_witness.zig");
const uniform_backdrop = @import("uniform_backdrop.zig");
const grid_solid_cells = @import("grid_solid_cells.zig");
const conic_png = @import("conic_png.zig");
const native_integral_mask_paint = @import("native_integral_mask_paint.zig");
const wide_gamut_tile = @import("wide_gamut_tile.zig");
const dashed_border = @import("dashed_border.zig");
const dotted_fit = @import("dotted_fit.zig");
const std = @import("std");
const cascade = @import("cascade");
const recovered = @import("recovered_page.zig");
const browser_tree = @import("browser_tree");
const static_xhtml = @import("static_xhtml_page.zig");
const intake = @import("intake");
const layout = @import("layout");
const ExteriorShadow = @import("exterior_shadow.zig");
const capsule_paint_owner = @import("capsule_paint_owner.zig");
const owned_effect_stream = @import("owned_effect_stream.zig");
const burin = @import("burin");
const native_text = @import("trusted_text");
const Instance = burin.instance.Instance;
const Kind = burin.instance.Kind;

pub const document_byte_limit = intake.max_input;
pub const parser_live_document_byte_limit = recovered.max_live_bytes;
pub const stylesheet_byte_limit = intake.stylesheet_byte_limit;
pub const certified_stylesheet_byte_limit = intake.certified_stylesheet_byte_limit;
pub const max_captured_linked_stylesheets = intake.max_captured_linked_stylesheets;
pub const max_expanded_captured_linked_stylesheets = intake.max_expanded_captured_linked_stylesheets;
pub const Certification = intake.Certification;
pub const MotionPreference = intake.MotionPreference;
pub const ColorPreference = intake.ColorPreference;
pub const Preferences = intake.Preferences;
pub const OwnedFormValue = intake.OwnedFormValue;
pub const OwnedFormSubmitSurface = intake.OwnedFormSubmitSurface;
pub const InitialSelectionProof = intake.InitialSelectionProof;
pub const InitialFileControlProof = intake.InitialFileControlProof;
pub const IndependentNoFileOwner = intake.IndependentNoFileOwner;
pub const NativeResetCensus = intake.NativeResetCensus;
pub const NativeInputParts = intake.NativeInputParts;
pub const OfflineImageCapture = intake.OfflineImageCapture;
pub const CharacterReference = intake.CharacterReference;
pub const StylesheetLoader = intake.StylesheetLoader;
pub const StylesheetResponse = intake.StylesheetResponse;
pub const ImportSheet = intake.ImportSheet;
pub const TrustedFonts = native_text.FontSet;
pub const PassiveDefaultSerif = native_text.PassiveDefaultSerif;
pub const preparePassiveDefaultSerif = native_text.preparePassiveDefaultSerif;
pub const StockCapture = native_text.StockCapture;
pub const StockProfile = native_text.StockProfile;
pub const CapturedFonts = native_text.CapturedFonts;
pub const AhemRegistration = intake.AhemRegistration;
pub const default_options: layout.Options = .{ .width = 450, .height = 240, .outer = 16, .padding = 8, .cell_width = 10, .line_height = 18 };
const paper = [4]f32{ 0.96, 0.97, 0.98, 1 };
const ink = [4]f32{ 0.11, 0.17, 0.24, 1 };
const primary = [4]f32{ 0.16, 0.37, 0.74, 1 };
const muted = [4]f32{ 0.41, 0.47, 0.55, 1 };
const white = [4]f32{ 1, 1, 1, 1 };
const max_instances = 4096;

const Action = struct { id: u32, name: []const u8, rect: layout.Rect, key: ?[]const u8 = null, vertical_64: ?layout.VerticalGeometry = null, horizontal_64: ?layout.HorizontalGeometry = null, href: ?[]const u8 = null };
pub const ActionIdentity = struct {
    state: *const anyopaque,
    lookup: *const fn (*const anyopaque, u32) ?[]const u8,
};

pub fn snapshot(allocator: std.mem.Allocator, source: []const u8, output: *std.Io.Writer) !void {
    return snapshotAt(allocator, source, default_options, output);
}

pub fn snapshotAt(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, output: *std.Io.Writer) !void {
    return snapshotWithStyles(allocator, source, options, null, output);
}

pub fn snapshotWithStyles(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, loader: ?StylesheetLoader, output: *std.Io.Writer) !void {
    return snapshotWithMotion(allocator, source, options, .no_preference, loader, output);
}

pub fn snapshotWithMotion(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, motion: MotionPreference, loader: ?StylesheetLoader, output: *std.Io.Writer) !void {
    return snapshotWithCertificate(allocator, source, options, motion, loader, null, output);
}

pub fn snapshotWithCertificate(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, motion: MotionPreference, loader: ?StylesheetLoader, receipt: ?*Certification, output: *std.Io.Writer) !void {
    return snapshotWithPreferences(allocator, source, options, .{ .motion = motion }, loader, receipt, output);
}

pub fn snapshotWithPreferences(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: Preferences, loader: ?StylesheetLoader, receipt: ?*Certification, output: *std.Io.Writer) !void {
    return snapshotWithTrustedFonts(allocator, source, options, prefs, loader, receipt, null, output);
}

pub fn snapshotWithTrustedFonts(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, preferences: Preferences, loader: ?StylesheetLoader, receipt: ?*Certification, fonts: ?*const TrustedFonts, output: *std.Io.Writer) !void {
    return snapshotImpl(allocator, source, options, preferences, loader, receipt, fonts, null, null, null, null, output);
}

const owned_form_paint_projection = @import("owned_form_paint_projection.zig");
pub const OwnedFormBgraRevision = @import("owned_form_native_bgra.zig").Revision;
pub const OwnedFormBgraEvidence = owned_form_paint_projection.Evidence;
const OwnedBgraDraft = struct {
    revision: OwnedFormBgraRevision,
    evidence: ?OwnedFormBgraEvidence = null,
};
const owned_window_form_doc = "6376b1f909c6b5d210d49f697e5092e5d87c6c2f407ec4426657ba8fb35c9a4a";
const owned_window_result_doc = "c70f05e6c76e11f02b05e403e7a28015de5e8eb4dbbdd5fcbaccd75bdf4c26f9";

/// Opt-in proof only for the existing, exact, authored passive search/form
/// loopback documents. Same certified paint plan before either writer runs.
/// Does not interpret or accept a new URL, document class, script, or loader.
pub fn snapshotWithOwnedFormBgra(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, preferences: Preferences, loader: StylesheetLoader, receipt: *Certification, fonts: *const TrustedFonts, revision: OwnedFormBgraRevision, output: *std.Io.Writer) !OwnedFormBgraEvidence {
    if (options.width != 420 or options.height != 260 or options.scroll_y != 0 or revision.revision == 0 or
        std.mem.allEqual(u8, &revision.nonce, 0) or preferences.owner_execution != null or
        preferences.body_geometry != .standards_block_fixture or !preferences.fragmentless_initial_snapshot or
        preferences.recovered_static_html or preferences.recovered_static_xhtml or preferences.recovered_parser_live_dom or
        preferences.owned_root_scroll or preferences.offline_images != null or preferences.pinned_ahem != null)
        return error.UnsupportedOwnedBurinSource;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    var own_surface: ?OwnedFormSubmitSurface = null;
    var p = preferences;
    if (std.mem.eql(u8, &hex, owned_window_form_doc)) {
        const proof = p.owned_form_value orelse return error.UnsupportedOwnedBurinSource;
        if (p.owned_form_submit_surface == null or !std.mem.eql(u8, &proof.document_sha256, &digest))
            return error.UnsupportedOwnedBurinSource;
        p.owned_form_submit_surface = &own_surface;
    } else if (!std.mem.eql(u8, &hex, owned_window_result_doc) or p.owned_form_value != null or p.owned_form_submit_surface != null) {
        return error.UnsupportedOwnedBurinSource;
    }

    var private_cert = receipt.*;
    var draft: OwnedBgraDraft = .{ .revision = revision };
    errdefer if (draft.evidence) |*prepared| prepared.frame.deinit();
    var private: std.Io.Writer.Allocating = .init(allocator);
    defer private.deinit();
    try snapshotImpl(allocator, source, options, p, loader, &private_cert, fonts, null, null, null, &draft, &private.writer);
    const evidence = draft.evidence orelse return error.UnsupportedOwnedBurinSource;
    if (preferences.owned_form_submit_surface != null and own_surface == null)
        return error.UnsupportedOwnedBurinSource;
    try output.writeAll(private.written());
    receipt.* = private_cert;
    if (preferences.owned_form_submit_surface) |surface| surface.* = own_surface;
    return evidence;
}

pub const DocumentOwnerExecution = intake.DocumentOwnerExecution;

/// Real ordinary snapshot, with one external owner across source through
/// ordered paint. No externally visible frame bytes are emitted until the
/// actual same-Frame paint completes. An application cannot install a
/// detached validated roster or replay another aperture through this call.
pub fn snapshotWithDocumentOwnerExecution(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, preferences: Preferences, loader: ?StylesheetLoader, receipt: ?*Certification, fonts: ?*const TrustedFonts, execution: *DocumentOwnerExecution.Execution, output: *std.Io.Writer) !DocumentOwnerExecution.Receipt {
    if (preferences.owner_execution != null) return DocumentOwnerExecution.held;
    try execution.start();
    errdefer execution.abort();
    var prefs = preferences;
    prefs.owner_execution = execution;
    const a = execution.allocator();
    const private_cert: ?*Certification = if (receipt) |caller| private: {
        const candidate = try a.create(Certification);
        candidate.* = caller.*;
        break :private candidate;
    } else null;
    defer if (private_cert) |candidate| a.destroy(candidate);
    var private: std.Io.Writer.Allocating = .init(a);
    defer private.deinit();
    try snapshotImpl(allocator, source, options, prefs, loader, private_cert, fonts, null, null, null, null, &private.writer);
    const proof = try execution.finish();
    try output.writeAll(private.written());
    if (receipt) |caller| caller.* = private_cert.?.*;
    return proof;
}

pub const OwnedScrollCertificate = @import("owned_scroll_extent.zig").Certified;

pub fn ownedScrollSnapshot(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, preferences: Preferences, loader: StylesheetLoader, receipt: *Certification, fonts: *const TrustedFonts, output: *std.Io.Writer) !OwnedScrollCertificate {
    if (!preferences.owned_root_scroll) return error.UnsupportedOwnedScrollScope;
    var certificate: OwnedScrollCertificate = undefined;
    try snapshotImpl(allocator, source, options, preferences, loader, receipt, fonts, &certificate, null, null, null, output);
    return certificate;
}

/// Paint a local initial frame using the live, connected parser tree.
pub fn snapshotRecoveredParserLive(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: Preferences, receipt: *Certification, executor: browser_tree.ParserTreeExecutor, output: *std.Io.Writer) !void {
    return snapshotImpl(allocator, source, options, prefs, null, receipt, null, null, executor, null, null, output);
}

/// Native intake may retain this frame only for the explicitly scoped mixed
/// initial group. No completed certificate, actions or extent leave it.
pub const PendingLiteralFigureProof = intake.PendingLiteralFigureProof;
pub const PendingLiteralFigureHost = intake.PendingLiteralFigureHost;
pub const PrivateLiteralAperture = struct {
    page: *intake.Frame,
    options: layout.Options,
    fonts: *const TrustedFonts,

    pub fn geometry(self: *const PrivateLiteralAperture) *const PendingLiteralFigureProof {
        return &self.page.pending_literal_figure_proof.?;
    }

    pub fn deinit(self: *const PrivateLiteralAperture, allocator: std.mem.Allocator) void {
        allocator.destroy(self.page);
    }

    /// Paint only as private raster storage, in response to the live
    /// transport key for this exact frame. The host must take a final
    /// complete readiness-set sample before any presentation.
    pub fn paintPrivate(self: *const PrivateLiteralAperture, allocator: std.mem.Allocator, issued: OfflineImageCapture.Responsive.Issued, private: *std.Io.Writer.Allocating) !void {
        const key = self.geometry();
        _ = try key.key.observe(issued);
        if (private.written().len != 0) return error.UnprovedPendingResponsiveGeometry;
        try paintPreparedFrameObserved(allocator, self.page, self.options, 1, null, self.fonts, null, null, key, null, &private.writer);
    }

    pub fn paintOpaquePrivate(self: *const PrivateLiteralAperture, allocator: std.mem.Allocator, issued: ?OfflineImageCapture.Responsive.Issued, witness: OfflineImageCapture.PendingOnly.Witness, private: *std.Io.Writer.Allocating) !void {
        const roster = self.page.pending_opaque_roster orelse return error.UnprovedPendingResponsiveGeometry;
        if (!roster.permitsPrivatePaint(witness) or private.written().len != 0)
            return error.UnprovedPendingResponsiveGeometry;
        const key = if (self.page.pending_literal_figure_proof) |*proof| proof else null;
        if (key) |expected| {
            _ = try expected.key.observe(issued);
        } else if (issued != null) return error.UnprovedPendingResponsiveGeometry;
        try paintPreparedFrameObserved(allocator, self.page, self.options, 1, null, self.fonts, null, null, key, &witness, &private.writer);
    }
};

pub fn preparePrivateLiteralAperture(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, preferences: Preferences, loader: StylesheetLoader, fonts: *const TrustedFonts) !PrivateLiteralAperture {
    const separate_opaque = if (preferences.offline_images) |capture| capture.pending_only != null else false;
    if ((preferences.pending_literal_figure == null and !separate_opaque) or preferences.owned_root_scroll or
        !preferences.fragmentless_initial_snapshot or options.scroll_y != 0)
        return error.UnprovedPendingLiteralFigureSource;
    var receipt: Certification = .{};
    var held: ?*intake.Frame = null;
    // The retention-only arm never paints, reads the pending PNG, or
    // publishes a completed snapshot through this discard writer.
    var discard: std.Io.Writer.Discarding = .init(&.{});
    try snapshotImpl(allocator, source, options, preferences, loader, &receipt, fonts, null, null, &held, null, &discard.writer);
    return .{ .page = held orelse return error.UnprovedPendingLiteralFigureGeometry, .options = options, .fonts = fonts };
}

fn snapshotImpl(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, preferences: Preferences, loader: ?StylesheetLoader, receipt: ?*Certification, fonts: ?*const TrustedFonts, scroll_certificate: ?*OwnedScrollCertificate, executor: ?browser_tree.ParserTreeExecutor, hold_literal: ?*?*intake.Frame, owned_bgra: ?*OwnedBgraDraft, output: *std.Io.Writer) !void {
    var prefs = preferences;
    prefs.copy_stroke_publication = .hold;
    if (prefs.recovered_parser_live_dom != (executor != null)) return error.InvalidStageTree;
    if (executor != null and (loader != null or fonts != null or scroll_certificate != null or prefs.recovered_static_xhtml))
        return error.InvalidStageTree;
    if (fonts) |registered| {
        if (prefs.body_geometry != .standards_block_fixture or receipt == null)
            return error.UncertifiedTrustedFontProfile;
        if (registered.passive_default_serif != null and
            (loader == null or executor != null or !prefs.navigation_links or prefs.owned_link_revision != null or
                prefs.owned_parent_href != null or prefs.owned_root_scroll or prefs.initial_pointer_outside or
                prefs.initial_focus != .unproved or prefs.scroll_behavior != .reject or options.scroll_y != 0 or
                prefs.recovered_static_html or prefs.recovered_static_xhtml))
            return error.UncertifiedPassiveDefaultFont;
        if (registered.ordinary_stock_default_serif and
            (loader != null or executor != null or hold_literal != null or scroll_certificate != null or
                prefs.reference_runtime != .chromium_158_linux_headless_stock or prefs.owned_root_scroll or
                prefs.plain_root_programmatic or prefs.plain_root_wheel or prefs.navigation_links or
                prefs.recovered_static_html or prefs.recovered_static_xhtml or prefs.owner_execution != null or
                prefs.offline_images != null or prefs.pinned_ahem != null or options.scroll_y != 0))
            return error.UncertifiedOrdinaryDefaultFont;
        prefs.text_metrics = registered.provider();
        prefs.capture_faces = registered.captureSink();
        if (hold_literal == null and scroll_certificate == null and executor == null and loader != null and
            !prefs.recovered_static_html and !prefs.recovered_static_xhtml and !prefs.navigation_links and
            prefs.fragmentless_initial_snapshot and prefs.initial_pointer_outside and prefs.initial_focus == .fresh_scripts_off and
            options.scroll_y == 0 and prefs.text_metrics.?.measure_tailwind_pre != null and prefs.text_metrics.?.measure_tailwind_ua_italic != null)
            prefs.copy_stroke_publication = .atomic_native_snapshot;
    }
    // A normal native snapshot may offer the owner account, not grant it.
    // The existing parser/cascade/font capture later activates it only if
    // it independently attests this exact document and transmitted sheets.
    const automatic: ?*DocumentOwnerExecution.Execution = candidate: {
        if (prefs.owner_execution != null or prefs.copy_stroke_publication != .atomic_native_snapshot or options.width != 1280 or options.height != 800)
            break :candidate null;
        const sink = prefs.capture_faces orelse break :candidate null;
        if (sink.exact_tailwind_plan_source == null) break :candidate null;
        break :candidate try DocumentOwnerExecution.Execution.prepareExactCaptureOffer(allocator);
    };
    defer if (automatic) |offer| allocator.destroy(offer);
    errdefer if (automatic) |offer| {
        if (offer.phase != .idle and offer.phase != .consumed) {
            intake.traceArchiveOwnerFailure(offer);
            offer.abort();
        }
    };
    prefs.exact_archive_owner_offer = automatic;
    const page = try allocator.create(intake.Frame);
    var retained = false;
    defer if (!retained) allocator.destroy(page);
    page.* = .{};
    if (executor) |live| {
        try recovered.prepareLive(allocator, source, options, prefs, receipt orelse return error.InvalidStageTree, page, live);
        // The parser realm and tree no longer exist. Do not publish any
        // actionable box that could outlive this one-shot local frame.
        for (page.boxes[0..page.result.boxes_written]) |box| {
            if (box.geometry.actionable or box.control) return error.UnsupportedParserLiveAction;
        }
    } else if (prefs.recovered_static_xhtml) {
        if (loader != null or prefs.recovered_static_html) return error.InvalidStageTree;
        try static_xhtml.prepare(allocator, source, options, prefs, receipt orelse return error.InvalidStageTree, page);
    } else if (prefs.recovered_static_html) {
        try recovered.prepareWithCapture(allocator, source, options, prefs, loader, receipt orelse return error.InvalidStageTree, page);
    } else try intake.buildWithPreferences(allocator, source, options, prefs, loader, receipt, page);
    if (scroll_certificate) |certificate| {
        const check = @import("owned_scroll_extent.zig");
        certificate.* = try check.certify(page, options, if (prefs.owned_keyboard_focus) |scope| scope.scrolling else false);
    }
    // The named standards fixture models a browser's opaque default canvas,
    // not the legacy prototype's tinted paper. Explicit and propagated ink
    // from intake wins; author paint on a hidden root has already been removed.
    if (prefs.body_geometry == .standards_block_fixture) {
        if (page.canvas_color == null) page.canvas_color = .{ .r = 255, .g = 255, .b = 255 };
        page.fallback_text_color = cascade.systemRgb(.canvas_text, .light);
    }
    if (hold_literal) |result| {
        if ((page.pending_literal_figure_proof == null and page.pending_opaque_roster == null) or !page.pending_responsive_aperture or
            page.badge_source_paint != null or executor != null or scroll_certificate != null)
            return error.UnprovedPendingLiteralFigureGeometry;
        result.* = page;
        retained = true;
        return;
    }
    const active_owner = prefs.owner_execution orelse if (automatic) |offer| (if (offer.phase != .idle) offer else null) else null;
    if (owned_bgra) |draft| {
        if (active_owner != null or page.pending_responsive_aperture or page.pending_literal_figure_proof != null or
            page.pending_opaque_roster != null or page.badge_source_paint != null or executor != null or scroll_certificate != null)
            return error.UnsupportedOwnedBurinSource;
        const generation = if (prefs.navigation_links) null else prefs.authored_container_generation orelse prefs.linked_container_generation orelse 1;
        return paintFrameWithOwnerExecution(allocator, page, options, generation, null, fonts, null, null, null, null, null, draft, output);
    }
    if (active_owner) |execution| {
        if (page.pending_responsive_aperture or page.pending_literal_figure_proof != null or page.pending_opaque_roster != null or executor != null or scroll_certificate != null)
            return DocumentOwnerExecution.held;
        const generation = if (prefs.navigation_links) null else prefs.authored_container_generation orelse prefs.linked_container_generation orelse 1;
        if (page.badge_source_paint) |bound| {
            const registered = fonts orelse return error.UnprovedBadgePaint;
            if (generation != 1) return DocumentOwnerExecution.held;
            var badge: InterruptedBadgeProof = .{ .generation = 1, .sources = undefined };
            for (bound.sources, &badge.sources) |record, *dest|
                dest.* = .{ .node = record.node, .parent = record.parent, .box_index = record.slot };
            try validateInterruptedBadge(page, options, 1, registered, badge);
        }
        if (automatic != null and execution == automatic.?) {
            var atomic: std.Io.Writer.Allocating = .init(execution.allocator());
            defer atomic.deinit();
            try paintFrameWithOwnerExecution(allocator, page, options, generation, null, fonts, null, null, null, null, execution, null, &atomic.writer);
            _ = try execution.finish();
            return output.writeAll(atomic.written());
        }
        return paintFrameWithOwnerExecution(allocator, page, options, generation, null, fonts, null, null, null, null, execution, null, output);
    }
    if (page.badge_source_paint) |bound| {
        if (page.pending_responsive_aperture) return error.UnprovedPendingResponsiveGeometry;
        const registered = fonts orelse return error.UnprovedBadgePaint;
        var badge: InterruptedBadgeProof = .{ .generation = 1, .sources = undefined };
        for (bound.sources, &badge.sources) |record, *dest|
            dest.* = .{ .node = record.node, .parent = record.parent, .box_index = record.slot };
        return paintOwnedInterruptedBadge(allocator, page, options, 1, registered, badge, output);
    }
    return paintPreparedFrame(allocator, page, options, if (prefs.navigation_links) null else prefs.authored_container_generation orelse prefs.linked_container_generation orelse 1, null, fonts, output);
}

/// Bounded, scripts-off, inline-styles-only fixture lane. Unlike the linked
/// first-frame profile, it makes no claim about an initially absent pointer.
pub fn scrollFixtureFrame(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, output: *std.Io.Writer) !u32 {
    const page = try allocator.create(intake.Frame);
    defer allocator.destroy(page);
    page.* = .{};
    var receipt: Certification = .{};
    try intake.buildWithPreferences(allocator, source, options, .{
        .body_geometry = .standards_block_fixture,
        .scroll_behavior = .static_fixed_offset,
        .plain_root_wheel = true,
        .reference_runtime = .chromium_158_linux_headless_stock,
    }, null, &receipt, page);
    // Start with integral full-width flow, no independent overflow or text
    // shaping. Broader scopes must supply a root scrollable overflow proof.
    const body = page.body_geometry orelse return error.UnsupportedScrollFixture;
    if (body.x != 0 or body.y != 0 or body.width != options.width or
        page.body_geometry_precision != null or page.result.document_height_64 != null or
        page.result.document_height != body.height or page.result.lines_written != 0 or
        page.backdrops.count != 0)
        return error.UnsupportedScrollFixture;
    for (page.boxes[0..page.result.boxes_written]) |box| {
        const rect = box.geometry.rect;
        if (@as(u64, rect.x) + rect.width > options.width) return error.UnsupportedScrollFixture;
    }
    if (page.canvas_color == null) page.canvas_color = .{ .r = 255, .g = 255, .b = 255 };
    page.fallback_text_color = cascade.systemRgb(.canvas_text, .light);
    try paintPreparedFrame(allocator, page, options, null, null, null, output);
    return page.result.document_height -| options.height;
}

/// Paint the bounded authored linked fixture using actual local stylesheet
/// bytes. The managed host owns the provenance and supplies no focus/hover
/// projection. Range is derived first at zero from measured normal flow.
pub fn linkedProgrammaticFixture(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, loader: StylesheetLoader, output: *std.Io.Writer) !u32 {
    return linkedProgrammaticObserved(allocator, source, options, loader, null, output);
}

pub const ProgrammaticDocumentProof = intake.ProgrammaticDocumentProof;
pub const LinkedAdmissionPhase = enum { measure, paint };
pub const LinkedPhaseObserver = struct {
    ctx: *anyopaque,
    before_repeat: *const fn (*anyopaque) anyerror!void,
    before_publish: *const fn (*anyopaque) anyerror!void,
    // Observed by the managed host. Intake rebinds this to its exact input.
    quiet_document: ?ProgrammaticDocumentProof = null,
    on_admission_failure: ?*const fn (*anyopaque, LinkedAdmissionPhase, anyerror, *const Certification) void = null,
};

pub fn linkedProgrammaticObserved(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, loader: StylesheetLoader, observer: ?LinkedPhaseObserver, output: *std.Io.Writer) !u32 {
    const extent = @import("root_scroll_extent.zig");
    const page = try allocator.create(intake.Frame);
    defer allocator.destroy(page);
    page.* = .{};
    var receipt: Certification = .{};
    const prefs: Preferences = .{
        .body_geometry = .standards_block_fixture,
        .scroll_behavior = .static_fixed_offset,
        .plain_root_programmatic = true,
        .programmatic_document = if (observer) |r| r.quiet_document else null,
        .reference_runtime = .chromium_158_linux_headless_stock,
    };
    var zero = options;
    zero.scroll_y = 0;
    intake.buildWithPreferences(allocator, source, zero, prefs, loader, &receipt, page) catch |err| {
        if (observer) |r| if (r.on_admission_failure) |cb| cb(r.ctx, .measure, err, &receipt);
        return err;
    };
    const body = page.body_geometry orelse return error.UnsupportedScrollFixture;
    const unit = layout.subpixels_per_px;
    const flow_end = page.result.document_height_64 orelse page.result.document_height * unit;
    const body_used = page.body_geometry_precision orelse layout.VerticalGeometry.fromRect(body);
    if (body.x != 0 or body_used.y_64 != 0 or body.width != options.width or body_used.height_64 != flow_end or
        page.result.lines_written != 0 or page.backdrops.count != 0)
        return error.UnsupportedScrollFixture;
    var measured = try extent.Extent.init(options.width, options.height);
    try measured.add(.{ .root_flow_end_64 = flow_end });
    for (page.boxes[0..page.result.boxes_written]) |box| {
        // All these flat, normal/contained-sticky rows were admitted by
        // intake. Reject extra contributions and paint whose overflow is
        // outside this fixture's proved model.
        const g = box.geometry;
        const certified_fixed_overlay = box.programmatic_viewport_fixed and box.intrinsic_overlay and g.horizontal != null;
        if ((!certified_fixed_overlay and (g.actionable or g.horizontal != null)) or
            g.continuations != null or box.outline != null or box.exterior_shadow != null)
            return error.UnsupportedScrollFixture;
        const r = g.rect;
        const used = g.precise orelse layout.VerticalGeometry.fromRect(r);
        const bounds: extent.Box = .{
            .x0 = if (g.horizontal) |h| h.x_px64 else @as(i64, r.x) * unit,
            .y0 = used.y_64,
            .x1 = if (g.horizontal) |h| @as(i64, h.x_px64) + h.width_px64 else (@as(i64, r.x) + r.width) * unit,
            .y1 = @as(i64, used.y_64) + used.height_64,
        };
        if (certified_fixed_overlay and (bounds.y0 < 0 or bounds.y1 > @as(i64, options.height) * unit))
            return error.UnsupportedScrollFixture;
        if (box.programmatic_viewport_fixed) {
            if (bounds.x0 < 0 or bounds.x1 > @as(i64, options.width) * unit)
                return error.UnsupportedScrollFixture;
            try measured.add(.{ .viewport_fixed = bounds });
        } else {
            if (bounds.y1 > flow_end) return error.UnsupportedScrollFixture;
            try measured.add(.{ .root_propagated = bounds });
        }
    }
    const range = try measured.finishPinnedDpr1();
    _ = try range.exactOffset(options.scroll_y);
    if (options.scroll_y != 0) {
        if (observer) |r| try r.before_repeat(r.ctx);
        page.* = .{};
        receipt = .{};
        intake.buildWithPreferences(allocator, source, options, prefs, loader, &receipt, page) catch |err| {
            if (observer) |r| if (r.on_admission_failure) |cb| cb(r.ctx, .paint, err, &receipt);
            return err;
        };
        const final_body = page.body_geometry orelse return error.UnsupportedScrollFixture;
        const final_used = page.body_geometry_precision orelse layout.VerticalGeometry.fromRect(final_body);
        const final_flow = page.result.document_height_64 orelse page.result.document_height * unit;
        if (final_body.x != 0 or final_body.width != options.width or final_used.y_64 != 0 or
            final_used.height_64 != flow_end or final_flow != flow_end or page.result.lines_written != 0 or page.backdrops.count != 0)
            return error.UnsupportedScrollFixture;
    }
    if (observer) |r| try r.before_publish(r.ctx);
    if (page.canvas_color == null) page.canvas_color = .{ .r = 255, .g = 255, .b = 255 };
    page.fallback_text_color = cascade.systemRgb(.canvas_text, .light);
    try paintPreparedFrame(allocator, page, options, null, null, null, output);
    return range.max_scroll_y;
}

const buffered_frame_owners = @import("buffered_frame_owners.zig");
pub const BufferedFrameMetadata = buffered_frame_owners.Buffer;
pub const BufferedFrameLimits = buffered_frame_owners.Limits;

/// Cold ordinary source/geometry/action inspection. It accepts only the
/// actual existing typed Frame from the current source pass. This does not
/// authorize paint or change regular CLI, site counts, or the 256 cap.
pub fn prepareBufferedOrdinarySnapshot(allocator: std.mem.Allocator, html: []const u8, options: layout.Options, generation: u32, identities: ?ActionIdentity, limits: BufferedFrameLimits) !BufferedFrameMetadata {
    const page = try allocator.create(intake.Frame);
    defer allocator.destroy(page);
    const blank = struct {
        const value: intake.Frame = .{};
    };
    @memcpy(std.mem.asBytes(page), std.mem.asBytes(&blank.value));
    try intake.build(allocator, html, options, page);
    return bindBufferedOrdinaryMetadata(allocator, page, options, generation, identities, limits);
}

fn bufferedAction(page: *const intake.Frame, index: usize, label: []const u8, identities: ?ActionIdentity) !?buffered_frame_owners.ActionInput {
    const item = &page.boxes[index];
    const g = &item.geometry;
    if (!g.actionable) return null;
    const rect = g.visible orelse return error.UnprovedBufferedAction;
    const y = if (g.visible_precise) |v| (v.y_64 + 63) / 64 else rect.y;
    if (g.visible_precise) |v|
        if (@as(u64, y) * 64 >= @as(u64, v.y_64) + v.height_64) return null;
    if (!item.control or item.disabled or page.hit(rect.x, y) != g.id)
        return error.UnprovedBufferedAction;
    const identity = if (identities) |resolver| resolver.lookup(resolver.state, item.source_node) else null;
    if (identities != null and identity == null) return null;
    return .{ .name = page.actionName(index, label), .token = identity };
}

noinline fn bindBufferedOrdinaryMetadata(allocator: std.mem.Allocator, page: *const intake.Frame, options: layout.Options, generation: u32, identities: ?ActionIdentity, limits: BufferedFrameLimits) !BufferedFrameMetadata {
    if (page.pending_responsive_aperture or page.owned_preview_replay != null or page.backdrops.count != 0 or
        page.touch_policy != null or page.retained_scrollbar_chrome != null or page.retained_scrollbar_none != null or page.local_polygon != null or
        page.calibrated_peel != null or page.calibrated_svg_rect != null or page.card_decoration_count != 0 or page.card_raster_count != 0)
        return error.UnprovedBufferedOwner;
    const doc = try page.owners();
    const count = doc.boxes.len;
    if (count > limits.owners or doc.lines.len > limits.lines) return error.BufferedFrameCapacity;
    // Reserve working input sidecars once; identity callbacks cannot be
    // repeated between sizing and publication. Strings remain borrowed
    // until Buffer.append copies them into its own bounded transaction.
    const borrow_bytes = std.math.mul(usize, count, @sizeOf(buffered_frame_owners.Input)) catch return error.BufferedFrameCapacity;
    // Both existing source-label lookup and native hit lookup can scan
    // the full old roster. Charge them independently of the retained
    // buffer's own sorting and source-order action preflight.
    const scans = std.math.mul(usize, count, count) catch return error.BufferedFrameCapacity;
    const lookup_work = std.math.mul(usize, scans, 2) catch return error.BufferedFrameCapacity;
    const borrow_work = std.math.add(usize, borrow_bytes, lookup_work) catch return error.BufferedFrameCapacity;
    if (borrow_bytes > limits.total_bytes or borrow_work > limits.work) return error.BufferedFrameCapacity;
    const rows = try allocator.alloc(buffered_frame_owners.Input, count);
    defer allocator.free(rows);
    var text_used: usize = 0;
    for (doc.boxes, rows, 0..) |*item, *row, i| {
        if (item.hidden_box_paint or item.intrinsic_overlay or item.control_group != null or item.owned_intrinsic_action or
            item.programmatic_viewport_fixed or item.rounded_svg_text_owner != null or item.opacity != 1 or item.native_plate != null or
            item.line_scroll_clip != null or item.orthogonal_overlay != null or item.outline != null or item.inset_shadow != null or
            item.exterior_shadow != null or item.border_image != null or item.inline_bands != null or item.inline_underline != null or
            item.underline or item.inline_svg_line != null or item.gap_rules != null or item.column_rule != null or
            page.svg_graphics[i] != null or page.background_svgs[i] != null or page.navigationHref(i) != null)
            return error.UnprovedBufferedOwner;
        const key = try doc.key(i);
        const label = page.label(key.geometry_id) orelse return error.UnprovedBufferedOwner;
        const action = try bufferedAction(page, i, label, identities);
        text_used = std.math.add(usize, text_used, label.len) catch return error.BufferedFrameCapacity;
        if (action) |act| {
            text_used = std.math.add(usize, text_used, act.name.len) catch return error.BufferedFrameCapacity;
            if (act.token) |token| text_used = std.math.add(usize, text_used, token.len) catch return error.BufferedFrameCapacity;
        }
        row.* = .{
            .key = .{ .slot = i, .source = key.source_node, .geometry_id = key.geometry_id },
            .paint_order = item.paint_order,
            .geometry = item.geometry,
            .lines = try doc.lineRange(i),
            .label = label,
            .control = if (item.disabled) .disabled else if (item.control) .observed_control else .none,
            .action = action,
        };
    }
    var lease = limits;
    lease.total_bytes -= borrow_bytes;
    lease.work -= borrow_work;
    var own = try BufferedFrameMetadata.init(allocator, .{ .width = options.width, .height = options.height, .scroll_y = options.scroll_y }, generation, page.result, text_used, lease);
    errdefer own.deinit(allocator);
    for (rows) |*row| try own.append(row.*);
    try own.seal();
    return own;
}

pub fn paintFrame(allocator: std.mem.Allocator, page: *const intake.Frame, options: layout.Options, generation: u32, identities: ?ActionIdentity, output: *std.Io.Writer) !void {
    return paintPreparedFrame(allocator, page, options, generation, identities, null, output);
}

/// Source ownership is supplied by the independently authenticated local
/// formatter. This narrow handoff only enables already measured paint; it
/// cannot register another box, line, action, or forged DOM identity.
pub const InterruptedBadgeProof = interrupted_badge.Proof;
pub fn paintOwnedInterruptedBadge(allocator: std.mem.Allocator, page: *const intake.Frame, options: layout.Options, generation: u32, fonts: *const TrustedFonts, proof: InterruptedBadgeProof, output: *std.Io.Writer) !void {
    try validateInterruptedBadge(page, options, generation, fonts, proof);
    // The original ordered border, opaque background stripe and trusted
    // label records still own their own ink in this ordinary paint path.
    return paintPreparedFrame(allocator, page, options, generation, null, fonts, output);
}

fn badgeRect(g: layout.Box) interrupted_badge.Rect {
    const v = g.precise orelse layout.VerticalGeometry.fromRect(g.rect);
    return .{
        .x = if (g.horizontal) |h| h.x_px64 else g.rect.x * 64,
        .y = v.y_64,
        .w = if (g.horizontal) |h| h.width_px64 else g.rect.width * 64,
        .h = v.height_64,
    };
}
fn badgeIntersects(a: interrupted_badge.Rect, b: interrupted_badge.Rect) bool {
    return @as(u64, a.x) < @as(u64, b.x) + b.w and @as(u64, b.x) < @as(u64, a.x) + a.w and
        @as(u64, a.y) < @as(u64, b.y) + b.h and @as(u64, b.y) < @as(u64, a.y) + a.h;
}

fn validateInterruptedBadge(page: *const intake.Frame, options: layout.Options, generation: u32, fonts: *const TrustedFonts, proof: InterruptedBadgeProof) !void {
    const fail = error.UnprovedBadgePaint;
    if (page.owned_preview_replay) |preview| {
        // A cold frame's viewport-excluded material can never be replayed
        // under a scroll or resized capture while still held for active ink.
        if (!preview.first_frame_only or options.scroll_y != 0 or preview.compound_viewport[0] != options.width or
            preview.compound_viewport[1] != options.height or preview.host.top < @as(i64, options.height) * 64 or
            preview.editor.top < @as(i64, options.height) * 64 or preview.panel.top < @as(i64, options.height) * 64 or
            preview.overlay.top < @as(i64, options.height) * 64 or preview.filter.len < 2)
            return error.UnprovedVisibleContainedPreviewPaint;
    }
    const input = try page.owners();
    if (options.scroll_y != 0 or page.backdrops.count != 0 or page.local_polygon != null or
        page.calibrated_peel != null or page.calibrated_svg_rect != null or page.card_decoration_count != 0 or
        page.card_raster_count != 0 or page.result.lines_written > page.lines.len) return fail;
    var records: [5]interrupted_badge.Input = undefined;
    var text: interrupted_badge.Text = undefined;
    const first_index = proof.sources[0].box_index;
    if (first_index >= input.boxes.len or input.boxes.len - first_index < records.len) return fail;
    const paint_order = input.boxes[first_index].paint_order;
    for (proof.sources, 0..) |decl, i| {
        const index = first_index + i;
        if (decl.box_index != index or decl.node == std.math.maxInt(u32)) return fail;
        const item = input.boxes[index];
        const g = item.geometry;
        // This bounded lane requires one ordinary adjacent paint run. The
        // stable order sort may preserve it but may not interleave any art.
        if (item.paint_order != paint_order or item.source_node != decl.node or g.id != decl.node + 1 or
            g.visible == null or g.actionable or item.control or item.disabled or item.hidden_box_paint or
            g.continuations != null or g.visible_text_overflow or item.rounded_svg_text_owner != null or
            item.programmatic_viewport_fixed or item.native_plate != null or item.outline != null or
            item.exterior_shadow != null or item.inset_shadow != null or item.opacity != 1 or item.border_image != null or
            item.inline_bands != null or item.orthogonal_overlay != null or item.inline_svg_line != null or
            item.underline or item.inline_underline != null or item.column_rule != null or item.gap_rules != null or item.cursor != null or
            item.intrinsic_overlay or item.control_group != null or !cascade.PaintRadius.squareAll(item.radii) or
            item.background_clip != .border_box or !std.meta.eql(item.used_padding, layout.Insets{}) or
            page.svg_graphics[index] != null or page.background_svgs[index] != null or page.navigationHref(index) != null)
            return fail;
        if (g.rect.x > layout.max_viewport_axis or g.rect.width > layout.max_viewport_axis or
            g.rect.y > layout.max_document_height or g.rect.height > layout.max_document_height) return fail;
        const rect = badgeRect(g);
        const nearest = layout.HorizontalGeometry{ .x_px64 = rect.x, .width_px64 = rect.w, .content_px64 = rect.w };
        const vert = layout.VerticalGeometry{ .y_64 = rect.y, .height_64 = rect.h };
        if (@as(u64, rect.x) + rect.w > @as(u64, options.width) * 64 or
            !std.meta.eql(nearest.project(vert), g.rect) or !std.meta.eql(g.visible.?, g.rect) or
            (g.visible_precise != null and !std.meta.eql(g.visible_precise.?, vert))) return fail;

        records[i] = .{ .role = @fromBackingInt(@intCast(i)), .source = item.source_node, .index = index, .rect = rect };
        if (i != 4) {
            if (g.line_count != 0) return fail;
        } else {
            if (g.line_count != 1 or g.first_line >= page.result.lines_written) return fail;
            const line = page.lines[g.first_line];
            const label = page.label(g.id) orelse return fail;
            if (label.len != 2 or !std.ascii.isDigit(label[0]) or !std.ascii.isDigit(label[1]) or
                line.node_id != g.id or line.byte_start != 0 or line.byte_end != label.len) return fail;
            const m = line.font orelse return fail;
            const color = item.color orelse return fail;
            if (m.font_px != 10 or m.justification_slots != 0 or color.a != 255 or page.glyphX64(index, 0) != m.x_64)
                return fail;
            const face = fonts.faceAt(m.face_id) orelse return fail;
            const band = records[3].rect;
            var last_x: u32 = 0;
            for (label, 0..) |digit, k| {
                if (page.inlineGlyphFace(index, k, m.face_id) != m.face_id or page.inlineGlyphSize(index, k, m.font_px) != m.font_px or
                    page.inlineGlyphRaise(index, k) != 0 or page.unicodeGlyphAt(index, k) != null or
                    !std.meta.eql(page.textColorAt(index, k), @as(?cascade.Color, color))) return fail;
                const xx = page.glyphX64(index, k);
                if (xx < m.x_64 or (k != 0 and xx <= last_x) or xx - m.x_64 >= m.advance_64 or page.glyphDrawSub64(index, k) >= 1024) return fail;
                last_x = xx;
                const glyph = page.asciiGlyphSubstitute(index, k) orelse try face.glyph(digit);
                const bound = (try face.outlines.designBounds(glyph)) orelse return fail;
                // Native glyph extrema must land inside the opaque stripe;
                // its exact shape/paint is still handled by the normal font path.
                const sc = 10.0 * 64.0 / @as(f64, @floatFromInt(face.metrics.units_per_em));
                const pen = @as(f64, @floatFromInt(xx)) + @as(f64, @floatFromInt(page.glyphDrawSub64(index, k))) / 1024;
                const baseline = @as(f64, @floatFromInt(m.baseline_64));
                if (pen + sc * @as(f64, @floatFromInt(bound.x_min)) < @as(f64, @floatFromInt(band.x)) or
                    pen + sc * @as(f64, @floatFromInt(bound.x_max)) > @as(f64, @floatFromInt(band.x + band.w)) or
                    baseline - sc * @as(f64, @floatFromInt(bound.y_max)) < @as(f64, @floatFromInt(band.y)) or
                    baseline - sc * @as(f64, @floatFromInt(bound.y_min)) > @as(f64, @floatFromInt(band.y + band.h))) return fail;
            }
            text = .{ .x = m.x_64, .top = m.top_64, .baseline = m.baseline_64, .advance = m.advance_64, .height = m.line_height_64 };
        }
        if (item.border_width != 0) return fail;
        if (i == 1) {
            const edge = item.border_edges orelse return fail;
            const ink_color = edge.top.color orelse return fail;
            if (ink_color.a == 0 or ink_color.a == 255) return fail;
            for ([_]intake.BorderEdge{ edge.top, edge.right, edge.bottom, edge.left }) |band| {
                if (band.width != 1 or band.style != .solid or band.current_color or
                    !std.meta.eql(band.color, @as(?cascade.Color, ink_color))) return fail;
            }
        } else if (item.border_edges != null) return fail;
        if (i == 3) {
            const bg = item.background_color orelse return fail;
            if (bg.a != 255) return fail;
        } else if (item.background_color != null) return fail;
    }
    const region = try interrupted_badge.geometry(proof, generation, records, text);
    if (@as(u64, region.y) + region.h > @as(u64, options.height) * 64)
        return fail;
    var attached = false;
    for (input.boxes, 0..) |item, i| {
        if (i >= first_index and i < first_index + records.len) continue;
        if (item.source_node == proof.sources[0].parent) {
            const parent = badgeRect(item.geometry);
            const wrapper = records[0].rect;
            if (attached or i >= first_index or item.geometry.id != item.source_node + 1 or item.paint_order > paint_order or
                wrapper.x < parent.x or wrapper.y < parent.y or @as(u64, wrapper.x) + wrapper.w > @as(u64, parent.x) + parent.w or
                @as(u64, wrapper.y) + wrapper.h > @as(u64, parent.y) + parent.h) return fail;
            attached = true;
        }
        for (proof.sources) |decl| {
            if (item.source_node == decl.node or item.geometry.id == decl.node + 1) return fail;
        }
        if (item.outline != null or item.exterior_shadow != null or item.native_plate != null or item.orthogonal_overlay != null or
            page.svg_graphics[i] != null or page.background_svgs[i] != null or item.geometry.visible_text_overflow or
            item.geometry.continuations != null or item.inline_svg_line != null) return fail;
        // Nonpainting ordinary ancestors may contain the scope; unrelated
        // intersecting drawable content has no checked compositing relation.
        if (item.geometry.visible != null and badgeIntersects(region, badgeRect(item.geometry)) and
            (item.geometry.line_count != 0 or item.geometry.actionable or item.control or item.background_color != null or item.border_edges != null or
                item.border_width != 0 or item.inset_shadow != null or item.inline_bands != null or item.border_image != null or item.opacity != 1))
            return fail;
    }
    if (!attached) return fail;
}

fn paintPreparedFrame(allocator: std.mem.Allocator, page: *const intake.Frame, options: layout.Options, generation: ?u32, identities: ?ActionIdentity, fonts: ?*const TrustedFonts, output: *std.Io.Writer) !void {
    return paintPreparedFrameObserved(allocator, page, options, generation, identities, fonts, null, null, null, null, output);
}

// Synchronous private verification hook; never retains Frame or event slices.
// No external call may inject an owner witness into produced canvas output.
const CapsuleReplay = struct {
    expected: capsule_paint_owner.Identity,
    query: capsule_paint_owner.Rect,
    result: ?CapsuleWitness = null,
};

const SvgInkReplay = struct { owner: capsule_paint_owner.Identity, result: ?SvgInkWitness = null };
const SvgInkLayer = struct { ordinal: usize, rgba: [4]u8 };
const SvgInkWitness = struct {
    owner: capsule_paint_owner.Identity,
    clip: svg_viewport_geometry.Rect64,
    layers: SvgInkLayers,
    event_ordinal: usize,
    before_rect: usize,
};

fn paintGapRules(
    events: *std.ArrayList(PaintEvent),
    allocator: std.mem.Allocator,
    before: usize,
    page: *const intake.Frame,
    item: intake.StyledBox,
    range: intake.GapRuleRange,
    options: layout.Options,
) !bool {
    const box = item.geometry;
    var emitted = false;
    if (item.hidden_box_paint or box.actionable or box.continuations != null or range.count == 0 or
        range.start > page.gap_rule_count or range.count > page.gap_rule_count - range.start)
        return error.UnsupportedGapDecorationGeometry;
    const unit = layout.subpixels_per_px;
    const vertical = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    const x_64 = if (box.horizontal) |horizontal| horizontal.x_px64 else box.rect.x * unit;
    const width_64 = if (box.horizontal) |horizontal| horizontal.width_px64 else box.rect.width * unit;
    if (x_64 % unit != 0 or vertical.y_64 % unit != 0) return error.UnsupportedGapDecorationGeometry;
    const host: layout.GapRuleGeometry.Size = .{ .inline_64 = width_64, .block_64 = vertical.height_64 };
    const bounds = if (page.gap_rule_grid_overhang) |grid|
        if (grid.source == box.id) try grid.aperture.boundsFor(host) else host
    else
        host;
    const visible_width_64 = @as(i64, options.width) * unit;
    const visible_height_64 = @as(i64, options.height) * unit;
    for (page.gap_rules[range.start..][0..range.count]) |paint| {
        const band = paint.rule;
        if (paint.source != box.id or band.x_64 > bounds.inline_64 or band.width_64 > bounds.inline_64 - band.x_64 or
            band.y_64 > bounds.block_64 or band.height_64 > bounds.block_64 - band.y_64)
            return error.UnsupportedGapDecorationGeometry;
        const x: i64 = @as(i64, x_64) + band.x_64;
        const y: i64 = @as(i64, vertical.y_64) + band.y_64 - @as(i64, options.scroll_y) * unit;
        const right = @min(visible_width_64, x + band.width_64);
        const bottom = @min(visible_height_64, y + band.height_64);
        const top = @max(0, y);
        const left = @max(0, x);
        if (left >= right or top >= bottom) continue;
        try addEvent(events, allocator, before, .{ .border = .{
            .points = .{ .{ .x = left, .y = top }, .{ .x = right, .y = top }, .{ .x = right, .y = bottom }, .{ .x = left, .y = bottom } },
            .color = colorOf(paint.color),
        } });
        emitted = true;
    }
    return emitted;
}

fn paintPreparedFrameObserved(allocator: std.mem.Allocator, page: *const intake.Frame, options: layout.Options, generation: ?u32, identities: ?ActionIdentity, fonts: ?*const TrustedFonts, capsule_replay: ?*CapsuleReplay, svg_replay: ?*SvgInkReplay, literal_scope: ?*const PendingLiteralFigureProof, opaque_scope: ?*const OfflineImageCapture.PendingOnly.Witness, output: *std.Io.Writer) !void {
    return paintFrameWithOwnerExecution(allocator, page, options, generation, identities, fonts, capsule_replay, svg_replay, literal_scope, opaque_scope, null, null, output);
}

fn paintFrameWithOwnerExecution(backing: std.mem.Allocator, page: *const intake.Frame, options: layout.Options, generation: ?u32, identities: ?ActionIdentity, fonts: ?*const TrustedFonts, capsule_replay: ?*CapsuleReplay, svg_replay: ?*SvgInkReplay, literal_scope: ?*const PendingLiteralFigureProof, opaque_scope: ?*const OfflineImageCapture.PendingOnly.Witness, execution: ?*DocumentOwnerExecution.Execution, owned_bgra: ?*OwnedBgraDraft, output: *std.Io.Writer) !void {
    const allocator = if (execution) |owner| owner.allocator() else backing;
    if (page.pending_opaque_roster) |owner| {
        const observed = opaque_scope orelse return error.UnprovedPendingResponsiveGeometry;
        if (!owner.permitsPrivatePaint(observed.*) or !page.pending_responsive_aperture)
            return error.UnprovedPendingResponsiveGeometry;
    } else if (opaque_scope != null) return error.UnprovedPendingResponsiveGeometry;
    // Preflight is private: an independently verified literal wire
    // observation and a grouped writer are prerequisites to publication.
    if (page.pending_literal_figure_proof) |*actual| {
        if (literal_scope != actual or !page.pending_responsive_aperture or options.scroll_y != 0 or
            capsule_replay != null or svg_replay != null or identities != null)
            return error.UnobservedPendingLiteralPng;
    } else if (literal_scope != null) return error.UnprovedPendingLiteralFigureGeometry;
    if (capsule_replay) |replay| replay.result = null;
    if (svg_replay) |replay| replay.result = null;
    const owners = try page.paintOwnerColumns();
    const input = owners.doc;
    try certifyDottedFrames(page, input.boxes, options);
    const view = input.presentation(options);
    const clip = [4]f32{ 0, 0, float(view.width), float(view.height) };

    // Reserve exact traversal and action words for the same immutable
    // geometry; no second hit roster or fallback viewport frame.
    const capacity = @import("paint_owner_workspace.zig").Workspace(Action);
    if (execution) |owner| {
        if (identities != null or capsule_replay != null or svg_replay != null or literal_scope != null or opaque_scope != null)
            return DocumentOwnerExecution.held;
        try owner.beginPaint(input, options);
        try owner.verifyFinalMaterial(page, input, options);
        const row = 3 * @sizeOf(usize) + @sizeOf(Action);
        const bytes = std.math.mul(usize, input.boxes.len, row) catch return DocumentOwnerExecution.held;
        const sort_work = try view.paintOrderWork();
        const sorting_and_hit = std.math.add(usize, std.math.mul(usize, sort_work, 2) catch return DocumentOwnerExecution.held, input.boxes.len) catch return DocumentOwnerExecution.held;
        try owner.charge(bytes, sorting_and_hit);
    }
    var owner_work = try capacity.init(allocator, input.boxes.len, layout.max_blocks, layout.max_blocks * (@sizeOf(usize) + @sizeOf(Action)));
    defer owner_work.deinit(allocator);
    const actions = owner_work.actions;
    const indexed_words = std.math.mul(usize, input.boxes.len, 2) catch return error.PresentationOwnerCapacity;
    const scoped_slots = try allocator.alloc(usize, indexed_words);
    defer allocator.free(scoped_slots);
    const label_owner = scoped_slots[0..input.boxes.len];
    const hit_index = scoped_slots[input.boxes.len..];
    try owners.bindLabels(label_owner, owner_work.indices);
    const native_hits = try page.preparePaintHits(owners, hit_index);
    var owner_cursor: intake.FrameOwnerColumns.Cursor = .{};
    var action_count: usize = 0;
    const storage = try allocator.alloc(Instance, max_instances);
    defer allocator.free(storage);
    var instances: PaintQueue = .{ .storage = storage };
    var events: std.ArrayList(PaintEvent) = .empty;
    defer events.deinit(allocator);
    var decorated = false;
    var drew_latin = false;
    var drew_captured_clusters = false;
    var drew_isolated_cyrl = false;
    var drew_canonical_ahem = false;
    var drew_direct_punctuation = false;
    var drew_punctuation_fallback: ?u32 = null;
    // The viewport canvas is exported separately. Paint the clipped body
    // backdrop before descendants, without inventing a DOM/action identity.
    if (page.body_paint) |body| {
        decorated = decorated or body.color.a != 255;
        try instances.pushVerticalRect(body.rect, body.precise, colorOf(body.color), 0);
        decorated = body.precise != null;
    }
    const canvas_color = if (page.canvas_color) |rgb| colorOf(rgb) else paper;
    if (page.calibrated_peel != null) {
        if (page.result.boxes_written != 0 or page.result.lines_written != 0 or
            page.body_paint != null or page.backdrops.count != 0 or options.scroll_y != 0 or
            page.local_polygon != null) return error.UnprovedCalibratedPeelScope;
        try addEvent(&events, allocator, 0, .{ .peel10 = &page.calibrated_peel.? });
        decorated = true;
    }
    if (page.calibrated_svg_rect) |*scope| {
        if (page.result.boxes_written != 0 or page.result.lines_written != 0 or page.body_paint != null or
            page.backdrops.count != 0 or options.scroll_y != 0 or page.local_polygon != null or page.calibrated_peel != null)
            return error.UnprovedSvgRectScope;
        try addEvent(&events, allocator, 0, .{ .svg_rect2 = scope });
        decorated = true;
    }
    if (page.svg_integral_mask) |*mask| {
        if (page.result.boxes_written != 0 or page.result.lines_written != 0 or page.body_paint != null or
            page.backdrops.count != 0 or options.scroll_y != 0 or page.local_polygon != null or
            page.calibrated_peel != null or page.calibrated_svg_rect != null) return error.UnprovedIntegralSvgMask;
        try addEvent(&events, allocator, 0, .{ .integral_svg_mask = mask });
        decorated = true;
    }
    const painted = try owners.stableOrder(owner_work.indices);
    const scale_groups = try page.scale_paint.paintGroups();
    var scale_plan: ScalePaintPlan = .{};
    if (scale_groups.len != 0 or page.scale_paint.ink_count != 0) {
        if (capsule_replay != null or svg_replay != null) return error.UnprovedScalePaintObservation;
        try scale_plan.prepare(page, painted, scale_groups, options.scroll_y);
        decorated = true;
    }
    var barriers: intake.BackdropLedger.Cursor = .{ .source = &page.backdrops };
    var pending_rounded_label: ?usize = null;
    for (painted, 0..) |box_index, rank| {
        const material_owner = try owner_cursor.next(owners, box_index, label_owner);
        try scale_plan.step(&events, allocator, instances.count, scale_groups, rank);
        if (try page.scale_paint.inkAt(box_index)) |owned| {
            if (pending_rounded_label != null) return error.UnprovedScalePaintMaterial;
            try enqueueScaleInk(&events, allocator, instances.count, page, box_index, owned, scale_groups, options.scroll_y);
            continue;
        }
        var item = material_owner.box.*;
        if (try grid_solid_cells.project(page, box_index, item, options)) |stock| {
            // Local paint copy only. The retained frame, authored CSSOM
            // opacity and actual position/clip are never changed.
            item.background_color = stock.background;
            item.border_edges = stock.edges;
            item.opacity = 1;
            decorated = true;
        }
        const box = item.geometry;
        const owned_inset = if (item.same_owner_rounded_inset) |expected|
            try prepareOwnedRoundedInset(page, input.boxes, box_index, expected, options)
        else
            null;
        const close_rounded = pending_rounded_label != null;
        if (close_rounded and (pending_rounded_label.? != box_index or item.rounded_svg_text_owner == null or
            box.visible == null or box.line_count != 1 or item.hidden_box_paint))
            return error.UnsupportedRoundedSvgOwner;
        if (page.local_polygon) |local_clip| if (local_clip.owner == box_index) {
            if (page.result.boxes_written != 1 or options.scroll_y != 0 or page.backdrops.count != 0 or
                instances.count != 0 or events.items.len != 0 or !std.meta.eql(local_clip.rect, box.rect))
                return error.UnsupportedClipPathGeometry;
            try addEvent(&events, allocator, 0, .{ .local_polygon = &page.local_polygon.? });
            decorated = true;
            continue;
        };
        if (barriers.visit(box_index, item.source_node) catch return error.UnsupportedBackdropFilterPaint) |effect| {
            // Only the current ordered prefix is available here. Vector
            // material or groups may affect it; no guessed bound for them.
            const prefix = instances.storage[0..instances.count];
            const isolated_identity = page.isolated_initial_backdrop == item.source_node and
                verifySeparatedUniformBackdrop(page, item, options, effect, prefix, events.items, fonts);
            if (!isolated_identity and events.items.len != 0) return error.UnsupportedBackdropFilterPaint;
            if (!isolated_identity and !verifyBackdropBarrier(item, options, canvas_color, effect, prefix)) {
                // Only the first owner on the actual root canvas can use
                // the active constant-prefix material. This record is
                // born at the same checked ledger cursor, not from a DOM
                // rectangle, caller-supplied token, or recalled frame.
                if (instances.count != 0 or painted[0] != box_index or box_index != 0)
                    return error.UnsupportedBackdropFilterPaint;
                const filtered = try prepareRootUniformBackdrop(page, item, options, effect);
                try addEvent(&events, allocator, instances.count, .{ .root_uniform_backdrop = filtered });
                decorated = true;
            }
        }
        if (box.continuations) |sequence| {
            if (item.hidden_box_paint) return error.UnsupportedVisibilityScope;
            // This admitted paint carrier is decoration-free solid color.
            // All physical slices belong to one non-actionable source node.
            if (box.actionable or box.line_count != 0 or item.control or item.opacity != 1 or
                item.border_width != 0 or item.border_edges != null or item.outline != null)
                return error.InconsistentLayout;
            const fill = if (item.background_color) |color| colorOf(color) else continue;
            decorated = decorated or fill[3] != 1;
            if (box.visible) |first| {
                try instances.pushVerticalRect(first, box.visible_precise, fill, box.id);
                decorated = decorated or box.visible_precise != null;
            }
            var fragments = sequence.iterator(box.rect, box.precise);
            while (fragments.next()) |fragment| {
                const clip_fragment = layout.clipVertical(fragment.rect, fragment.precise, options.height, options.scroll_y) orelse continue;
                try instances.pushVerticalRect(clip_fragment.rect, clip_fragment.precise, fill, box.id);
                decorated = decorated or clip_fragment.precise != null;
            }
            continue;
        }
        if (item.exterior_shadow) |effect| if (!item.hidden_box_paint) switch (effect) {
            .viewport_excluded_pair => |layers| {
                // Retained real shadow, containing geometry and source
                // still present. Re-check the actual paint revision.
                if (try intake.paintPairIntersects(box, layers, options))
                    return error.UnprovedExteriorPairPaint;
            },
            .single => |shadow| if (shadow.color.a != 0) {
                const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
                if (!cascade.PaintRadius.squareAll(item.radii) or box.continuations != null or
                    box.horizontal != null or v.y_64 % 64 != 0 or v.height_64 % 64 != 0 or item.opacity != 1)
                    return error.UnsupportedExteriorShadowScope;
                decorated = (try paintExteriorMask(&instances, box.rect, shadow, options)) or decorated;
            },
        };
        if (box.visible == null and !box.visible_text_overflow and item.outline == null) {
            // A scrolled-off host can still own visible overflowing ink.
            // Do not reopen other phases of this invisible source box.
            if (page.gap_rule_grid_overhang) |grid| if (grid.source == box.id) {
                const range = item.gap_rules orelse return error.UnsupportedGapDecorationGeometry;
                decorated = (try paintGapRules(&events, allocator, instances.count, page, item, range, options)) or decorated;
            };
            continue;
        }
        if (item.native_plate) |plate| {
            if (item.ordinary_flow_corner_basis != null) return error.UnsupportedCornerPaintScope;
            // Paint-only representation of a certified fully visible
            // physical child. It neither changes flow nor emits actions.
            const rect = box.visible orelse return error.UnprovedNativePlate;
            if (fonts == null or options.scroll_y != 0 or box.actionable or box.line_count != 0 or
                item.opacity != 1 or box.continuations != null or item.hidden_box_paint or
                !std.meta.eql(rect, box.rect) or rect.width < 2 or rect.height < 2 or
                item.background_color != null or item.border_edges != null or page.svg_graphics[box_index] != null)
                return error.UnprovedNativePlate;
            if (box.horizontal) |h| if (h.x_px64 != rect.x * 64 or h.width_px64 != rect.width * 64) return error.UnprovedNativePlate;
            if (box.precise) |v| if (v.y_64 != rect.y * 64 or v.height_64 != rect.height * 64) return error.UnprovedNativePlate;
            try addEvent(&events, allocator, instances.count, .{ .ordered_plate = .{
                .bounds = .{ .left = @intCast(rect.x), .top = @intCast(rect.y), .right = @intCast(rect.x + rect.width), .bottom = @intCast(rect.y + rect.height) },
                .ink = plate,
            } });
            decorated = true;
            continue;
        }
        const label = try material_owner.label();
        var rect: layout.Rect = box.visible orelse .{ .x = 0, .y = 0, .width = 0, .height = 0 };
        if (item.owned_intrinsic_action and box.visible != null) {
            const h = box.horizontal orelse return error.InconsistentHit;
            // The outward integer cover is exact for the integer hit API.
            // A fractional left edge or viewport clipping needs more proof.
            const unit = layout.subpixels_per_px;
            if (h.x_px64 != rect.x * unit or h.x_px64 + h.width_px64 > options.width * unit)
                return error.InconsistentHit;
            rect.width = (h.width_px64 + unit - 1) / unit;
        }
        const hit_y = if (item.intrinsic_overlay) rect.y + rect.height / 2 else if (box.visible_precise) |v| (v.y_64 + 63) / 64 else rect.y;
        const has_hit_y = if (box.visible_precise) |v| @as(u64, hit_y) * 64 < @as(u64, v.y_64) + v.height_64 else true;
        if (box.visible != null and box.actionable and has_hit_y) {
            if (native_hits.hit(if (item.intrinsic_overlay) rect.x + rect.width / 2 else rect.x, hit_y) != box.id) return error.InconsistentHit;
            const owner = material_owner.key;
            if (owner.source_node != item.source_node or owner.geometry_id != box.id)
                return error.InconsistentHit;
            const identity = if (identities) |resolver| resolver.lookup(resolver.state, owner.source_node) else null;
            if (identities == null or identity != null) {
                if (action_count == actions.len) return error.PresentationOwnerCapacity;
                actions[action_count] = .{ .id = owner.geometry_id, .name = try material_owner.name(label), .rect = rect, .key = identity, .vertical_64 = box.visible_precise, .horizontal_64 = if (item.control_group != null or item.owned_intrinsic_action) box.horizontal else null, .href = try material_owner.href() };
                action_count += 1;
            }
        }
        if (item.opacity != 1) {
            // Rounded 8-bit group intermediates have not reconciled with
            // Chromium when a separate translucent background is present.
            if (item.background_color) |bg| if (bg.a != 255) return error.UnverifiedTranslucentOpacityGroup;
            decorated = true;
            try addScopeEvent(&events, allocator, instances.count, .{ .open_group = item.opacity }, scopeOwner(.opacity, box_index, item));
        }
        const unequal_precise_horizontal = if (box.horizontal) |h|
            !dashed_border.sameIntegralHorizontal(box.rect.x, box.rect.width, h.x_px64, h.width_px64)
        else
            false;
        if (item.border_edges) |edges| if (box.visible != null and (unequal_precise_horizontal or box.actionable or
            box.continuations != null or !cascade.PaintRadius.squareAll(item.radii)))
        {
            for ([_]intake.BorderEdge{ edges.top, edges.right, edges.bottom, edges.left }) |edge|
                if (edge.width != 0 and edge.style == .dashed) return error.UnsupportedDashedBorderScope;
        };
        const control = item.control;
        if (item.inset_shadow != null and owned_inset == null and (!cascade.PaintRadius.squareAll(item.radii) or item.background_clip != .border_box or box.continuations != null))
            return error.UnsupportedInsetShadowScope;
        decorated = decorated or box.visible_precise != null;
        if (owned_inset) |material| {
            try addEvent(&events, allocator, instances.count, material);
            decorated = true;
        } else if (item.ordinary_flow_corner_basis) |basis| {
            const rgb = item.background_color orelse return error.UnsupportedCornerPaintScope;
            if (basis.source != item.source_node or basis.source != box.id or control or box.actionable or
                item.control_group != null or item.hidden_box_paint or item.opacity != 1 or item.border_width != 0 or
                (item.border_edges != null and !std.meta.eql(item.border_edges.?.widths(), layout.Insets{})) or
                item.background_clip != .border_box or item.outline != null or item.inset_shadow != null or
                item.exterior_shadow != null or item.line_scroll_clip != null or
                material_owner.background.* != null or page.svg_graphics[box_index] != null or
                scale_groups.len != 0 or options.scroll_y != 0)
                return error.UnsupportedCornerPaintScope;
            if (box.visible != null) {
                const w = @as(f64, @floatFromInt(basis.width64)) / 64;
                const h = @as(f64, @floatFromInt(basis.height64)) / 64;
                try addRounded(&events, allocator, instances.count, .{
                    .x = @as(f64, @floatFromInt(basis.x64)) / 64,
                    .y = @as(f64, @floatFromInt(basis.y64)) / 64,
                    .w = w,
                    .h = h,
                    .radii = try cascade.PaintRadius.resolve(item.radii, w, h),
                }, null, colorOf(rgb));
                decorated = true;
            }
        } else if (item.parent_assigned_flex_solid) {
            const rgb = item.background_color orelse return error.UnsupportedFractionalFlexGap;
            const used = box.horizontal orelse return error.UnsupportedFractionalFlexGap;
            if (rgb.a != 255 or box.id != item.source_node or box.actionable or box.line_count != 0 or
                item.hidden_box_paint or box.continuations != null or item.border_width != 0 or
                (item.border_edges != null and !std.meta.eql(item.border_edges.?.widths(), layout.Insets{})) or
                item.opacity != 1 or item.outline != null or item.control or item.control_group != null or
                item.background_clip != .border_box or !cascade.PaintRadius.squareAll(item.radii) or
                item.exterior_shadow != null or item.inset_shadow != null or item.line_scroll_clip != null or
                material_owner.background.* != null or page.svg_graphics[box_index] != null or
                scale_groups.len != 0 or options.scroll_y != 0)
                return error.UnsupportedFractionalFlexGap;
            if (box.visible) |shown| {
                if (!std.meta.eql(shown, box.rect) or box.visible_precise != null or box.precise != null or
                    used.width_px64 == 0 or used.content_px64 != used.width_px64 or
                    @as(u64, used.x_px64) + used.width_px64 > @as(u64, options.width) * 64)
                    return error.UnsupportedFractionalFlexGap;
                // Keep the finalized mathematical width. The renderer
                // may not replace it with a viewport-rounded integer.
                try instances.push(.{
                    .kind = @backingInt(Kind.rect),
                    .rect = .{ float(used.x_px64) / 64, float(shown.y), float(used.width_px64) / 64, float(shown.height) },
                    .fill_rgba = colorOf(rgb),
                    .node_id = box.id,
                });
                decorated = true;
            }
        } else if (item.stock_fractional_opaque_rect) {
            const rgb = item.background_color orelse return error.UnsupportedFractionalFlexGap;
            if (rgb.a != 255 or box.actionable or box.line_count != 0 or item.hidden_box_paint or box.continuations != null or
                item.border_width != 0 or (item.border_edges != null and !std.meta.eql(item.border_edges.?.widths(), layout.Insets{})) or
                item.opacity != 1 or item.outline != null or item.control or item.control_group != null or
                item.background_clip != .border_box or !cascade.PaintRadius.squareAll(item.radii) or
                item.exterior_shadow != null or item.inset_shadow != null or material_owner.background.* != null or
                page.svg_graphics[box_index] != null)
                return error.UnsupportedFractionalFlexGap;
            if (box.visible) |paint_slice| {
                const snapped = if (box.visible_precise) |vertical| vertical.snapRect(paint_slice.x, paint_slice.width) else paint_slice;
                if (snapped.width != 0 and snapped.height != 0) try instances.pushRect(snapped, colorOf(rgb), box.id);
            }
        } else if (item.stock_root_border_band) |band| {
            const edges = item.border_edges orelse return error.UnsupportedPositionScope;
            const edge = switch (band.side) {
                .top => edges.top,
                .right => edges.right,
                .bottom => edges.bottom,
                .left => edges.left,
            };
            const rgb = edge.color orelse return error.UnsupportedPositionScope;
            if (edge.style != .solid or edge.width != band.thickness or rgb.a != 255 or
                !std.meta.eql(edges.widths(), band.edges()) or item.source_node != band.source or
                item.hidden_box_paint or item.background_color != null or item.opacity != 1 or item.control or
                item.control_group != null or item.outline != null or item.exterior_shadow != null or item.inset_shadow != null or
                item.border_image != null or !cascade.PaintRadius.squareAll(item.radii) or item.background_clip != .border_box or
                page.svg_graphics[box_index] != null or material_owner.background.* != null)
                return error.UnsupportedPositionScope;
            const paint = try band.documentPaint(box);
            if (layout.clipVertical(paint, null, options.height, options.scroll_y)) |shown| {
                try instances.pushRect(shown.rect, colorOf(rgb), box.id);
            }
        } else if (!item.hidden_box_paint and box.visible != null and (item.control_group != null or !cascade.PaintRadius.squareAll(item.radii) or (item.background_color != null and item.background_clip != .border_box))) {
            if (control or (box.actionable and item.control_group == null)) return error.UnsupportedCornerPaintScope;
            const painted_corners = try paintRoundedElement(&events, allocator, instances.count, item, options.scroll_y, material_owner.background.* != null);
            decorated = decorated or painted_corners;
            // Admission proves the image does not meet either the borders
            // or a rounded corner, so this event cannot overpaint them.
            decorated = (try addBackgroundSvg(&events, allocator, instances.count, page, box_index, options.scroll_y)) or decorated;
        } else if (!item.hidden_box_paint and box.visible != null) {
            const background_rect = if (item.snap_rectangular_css_paint and box.visible_precise != null)
                box.visible_precise.?.snapRect(rect.x, rect.width)
            else
                rect;
            const background_precise = if (item.snap_rectangular_css_paint) null else box.visible_precise;
            const border_rect = if (item.snap_rectangular_css_paint and box.precise != null)
                box.precise.?.snapRect(box.rect.x, box.rect.width)
            else
                box.rect;
            const border_precise = if (item.snap_rectangular_css_paint) null else box.precise;
            if (item.background_color) |rgb| {
                decorated = decorated or rgb.a != 255;
                if (background_rect.height != 0) try instances.pushVerticalRect(background_rect, background_precise, colorOf(rgb), box.id);
            } else if (control) {
                try instances.pushVerticalRect(rect, box.visible_precise, if (item.disabled) muted else primary, box.id);
            }
            decorated = (try addBackgroundSvg(&events, allocator, instances.count, page, box_index, options.scroll_y)) or decorated;
            if (item.inset_shadow) |shadow| {
                if (shadow.color.a != 0 and item.paint_sticky_inset_band) {
                    // Clip a real no-blur inset to the used background
                    // box. Its square integral band shares the background's
                    // device-pixel snapped horizontal edges. Applying the
                    // authored alpha over the true base leaves the ancestor
                    // backdrop and each independent compositing phase intact.
                    if (shadow.y != 0 or shadow.spread != 0 or shadow.x == 0 or @abs(shadow.x) > box.rect.width)
                        return error.UnsupportedInsetShadowScope;
                    const width = @abs(shadow.x);
                    const x = box.rect.x + if (shadow.x < 0) box.rect.width - width else 0;
                    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
                    if (layout.clipVertical(v.toRect(x, width), v.optional(), options.height, options.scroll_y)) |shade|
                        try instances.pushVerticalRect(shade.rect, shade.precise, colorOf(shadow.color), box.id);
                    decorated = true;
                } else if (shadow.color.a != 0) {
                    const edges = item.border_edges;
                    const left = if (edges) |e| e.left.width else item.border_width;
                    const right = if (edges) |e| e.right.width else item.border_width;
                    const top = if (edges) |e| e.top.width else item.border_width;
                    const bottom = if (edges) |e| e.bottom.width else item.border_width;
                    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
                    const unit = layout.subpixels_per_px;
                    const h = v.height_64 -| ((top + bottom) * unit);
                    const w = box.rect.width -| (left + right);
                    if (w != 0 and h != 0) {
                        const width_px64 = if (box.horizontal) |horiz| horiz.width_px64 -| ((left + right) * unit) else w * unit;
                        const full_legacy = shadow.x == 0 and shadow.y == 0 and
                            (shadow.spread * 2 * unit >= width_px64 or shadow.spread * 2 * unit >= h);
                        const fill = if (shadow.color.a == 255) shadow.color else compositeStockOpaqueShadow(shadow.color, item.background_color) orelse
                            return error.UnsupportedInsetShadowBackdrop;
                        if (full_legacy) {
                            const inside: layout.VerticalGeometry = .{ .y_64 = v.y_64 + top * unit, .height_64 = h };
                            const region = inside.toRect(box.rect.x + left, w);
                            if (layout.clipVertical(region, inside.optional(), options.height, options.scroll_y)) |shadow_clip| {
                                decorated = decorated or shadow_clip.precise != null;
                                try instances.pushVerticalRect(shadow_clip.rect, shadow_clip.precise, colorOf(fill), box.id);
                            }
                        } else {
                            if (box.horizontal != null) return error.UnsupportedInsetShadowPartialCoverage;
                            decorated = (try paintInsetBands(&instances, box.id, box.rect.x + left, v.y_64 + top * unit, w, h, shadow, fill, options)) or decorated;
                        }
                    }
                }
            }
            if (item.border_image) |image| {
                // Slice in the complete device-snapped image area; viewport
                // and ancestor clipping apply to the two destination edges.
                const image_clip = if (box.visible_precise) |v| v.snapRect(rect.x, rect.width) else rect;
                for (image.edges) |edge| {
                    const snapped: layout.Rect = .{
                        .x = @intCast(edge.x),
                        .y = @intCast(edge.y),
                        .width = edge.width,
                        .height = edge.height,
                    };
                    const active = layout.clipVertical(snapped, null, options.height, options.scroll_y) orelse continue;
                    const x0 = @max(image_clip.x, active.rect.x);
                    const x1 = @min(image_clip.x + image_clip.width, active.rect.x + active.rect.width);
                    const y0 = @max(image_clip.y, active.rect.y);
                    const y1 = @min(image_clip.y + image_clip.height, active.rect.y + active.rect.height);
                    if (x0 < x1 and y0 < y1) try instances.pushRect(.{
                        .x = x0,
                        .y = y0,
                        .width = x1 - x0,
                        .height = y1 - y0,
                    }, colorOf(image.color), box.id);
                }
            } else if (item.border_edges) |edges| {
                const before = events.items.len;
                try paintIndependentEdges(&events, allocator, instances.count, border_rect, border_precise, options.scroll_y, .{
                    paintEdge(edges.top), paintEdge(edges.right), paintEdge(edges.bottom), paintEdge(edges.left),
                }, alphaBorderBackdrop(item, material_owner.background.* != null));
                decorated = decorated or events.items.len != before;
            } else if (item.border_width != 0) {
                const border = if (item.border_color) |rgb| colorOf(rgb) else if (item.color) |rgb| colorOf(rgb) else ink;
                if (border_precise != null) {
                    decorated = true;
                    const edge = PaintEdge{ .width = item.border_width, .color = border };
                    try paintIndependentEdges(&events, allocator, instances.count, border_rect, border_precise, options.scroll_y, @splat(edge), null);
                } else try paintBorder(&instances, border_rect, item.border_width, options, border, box.id);
            }
        }
        if (material_owner.svg.*) |graphic| if (graphic.count != 0) {
            if (item.hidden_box_paint) return error.UnsupportedVisibilityScope;
            if (box.visible == null or (box.horizontal != null and !item.intrinsic_overlay and !graphic.blockified_flex and !graphic.exact_block_viewport and item.inline_svg_line == null) or box.continuations != null or box.actionable)
                return error.UnsupportedSvgGeometry;
            var svg_vertical = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
            if (item.inline_svg_line) |line| {
                svg_vertical.y_64 += line.offset_y_64;
                svg_vertical.height_64 = line.svg_height_64;
            }
            const positioned_clip = if (page.usedPositionedSvg(box_index)) |phase| clip: {
                if (!phase.default_svg_clip or phase.padding_y_64 == null or options.scroll_y != 0 or
                    item.inline_svg_line != null or graphic.blockified_flex or graphic.exact_block_viewport or
                    graphic.owned_inline_root_clip or graphic.cover or graphic.rounded_clip_owner != null)
                    break :clip null;
                const exact = phase.aperture64(0) orelse break :clip null;
                const device = svg_viewport_geometry.positionedRootClip(.{
                    .x = exact.x,
                    .y = exact.y,
                    .width = exact.width,
                    .height = exact.height,
                    .parent_y64 = phase.padding_y_64.?,
                    .view = .{ graphic.view_box.x, graphic.view_box.y, graphic.view_box.width, graphic.view_box.height },
                    .viewport = .{ options.width, options.height },
                }) orelse break :clip null;
                break :clip OwnedPositionedSvgClip{ .device = device, .slot = box_index, .source = .{ .node = item.source_node, .box_id = box.id } };
            } else null;
            const wide_stroke = page.retained_wide_strokes.get(box_index);
            if (wide_stroke) |checked_stroke| {
                if (checked_stroke.actual_rank != item.paint_order or checked_stroke.node != item.source_node or checked_stroke.box_id != box.id)
                    return error.UnprovedWideStrokeOwner;
            }
            const svg_paint: SvgPaint = .{
                .wide_stroke = wide_stroke,
                .graphic = graphic,
                .positioned_clip = positioned_clip,
                .page = page,
                .rect = if (item.inline_svg_line) |line|
                    if (line.image_width_64 != null and box.horizontal != null)
                        box.horizontal.?.project(svg_vertical)
                    else
                        svg_vertical.toRect(box.rect.x, line.width)
                else
                    box.rect,
                .horizontal = box.horizontal,
                .vertical = svg_vertical,
                .inline_strut = item.inline_svg_line != null and !graphic.exact_block_viewport,
                .scroll_y = options.scroll_y,
            };
            if (graphic.rounded_followed_by_label) |label_slot| {
                if (close_rounded or graphic.rounded_clip_owner == null or label_slot != box_index + 1 or
                    label_slot >= page.result.boxes_written or page.boxes[label_slot].rounded_svg_text_owner != graphic.rounded_clip_owner)
                    return error.UnsupportedRoundedSvgOwner;
                const clip_slot = graphic.rounded_clip_owner.?;
                if (clip_slot >= input.boxes.len) return error.UnsupportedRoundedSvgOwner;
                try addScopeEvent(&events, allocator, instances.count, .{ .open_rounded_svg_group = svg_paint }, scopeOwner(.rounded_svg, clip_slot, input.boxes[clip_slot]));
                pending_rounded_label = label_slot;
            }
            try addEvent(&events, allocator, instances.count, .{ .svg = svg_paint });
            decorated = true;
        };
        if (item.column_rule) |rule| {
            if (item.hidden_box_paint) return error.UnsupportedVisibilityScope;
            const legacy = if (box.column_decoration) |one| [1]layout.ColumnDecoration{one} else undefined;
            const bands: []const layout.ColumnDecoration = if (box.column_bands) |*sets|
                sets.items[0..sets.len]
            else if (box.column_decoration != null)
                &legacy
            else
                &.{};
            for (bands) |columns| {
                const vertical = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
                const unit = layout.subpixels_per_px;
                const y = @as(i64, vertical.y_64) + @as(i64, columns.content_top) * unit + columns.set_offset_64 - @as(i64, options.scroll_y) * unit;
                const top = @max(0, y);
                const bottom = @min(y + columns.height_64, @as(i64, options.height) * unit);
                if (top < bottom and columns.occupied > 1) {
                    const origin = @as(i64, box.rect.x) + columns.content_left;
                    for (0..columns.occupied - 1) |index| {
                        const column_x = origin + @as(i64, @intCast(index)) * columns.pitch;
                        const middle_64 = @divExact((2 * column_x + columns.width + columns.pitch) * unit, 2);
                        const left = middle_64 - @divExact(@as(i64, rule.width) * unit, 2);
                        const right = left + @as(i64, rule.width) * unit;
                        try addEvent(&events, allocator, instances.count, .{ .border = .{
                            .points = .{ .{ .x = left, .y = top }, .{ .x = right, .y = top }, .{ .x = right, .y = bottom }, .{ .x = left, .y = bottom } },
                            .color = colorOf(rule.color),
                        } });
                    }
                    decorated = true;
                }
            }
        }
        if (item.gap_rules) |range|
            decorated = (try paintGapRules(&events, allocator, instances.count, page, item, range, options)) or decorated;
        if (item.inline_bands) |stripe| {
            if (item.hidden_box_paint) return error.UnsupportedInlineBandScope;
            for (stripe.items[0..stripe.count]) |part| try addEvent(&events, allocator, instances.count, .{
                .inline_band = .{ .paint = part, .scroll = options.scroll_y },
            });
            decorated = decorated or stripe.count != 0;
        }
        for (page.card_rasters[0..page.card_raster_count]) |paint| {
            if (paint.owner != box_index) continue;
            if (item.hidden_box_paint or box.actionable or box.continuations != null)
                return error.UnsupportedIndexedPngPaint;
            if (paint.kind == .literal_img and (options.scroll_y != 0 or page.card_raster_count != 1 or
                item.opacity != 1 or item.background_color != null or page.svg_graphics[box_index] != null or
                page.background_svgs[box_index] != null or page.backdrops.count != 0 or
                scale_groups.len != 0 or page.scale_paint.ink_count != 0 or
                @as(u64, box.rect.x) + box.rect.width > options.width or
                @as(u64, box.rect.y) + box.rect.height > options.height))
                return error.UnprovedIndexedHtmlImage;
            const count = @as(usize, paint.width) * paint.height;
            if (@as(usize, paint.start) + count > page.card_pixels_used) return error.InconsistentLayout;
            try addEvent(&events, allocator, instances.count, .{ .card_raster = .{
                .pixels = page.card_pixels[paint.start..][0..count],
                .width = paint.width,
                .height = paint.height,
                .dest = paint.dest,
                .scroll = options.scroll_y,
                .kind = paint.kind,
            } });
            decorated = true;
        }
        for (page.card_decorations[0..page.card_decoration_count]) |paint| {
            if (paint.owner != box_index) continue;
            if (item.hidden_box_paint or box.actionable or box.continuations != null) return error.UnsupportedSvgGeometry;
            try addEvent(&events, allocator, instances.count, .{ .svg = .{
                .graphic = paint.graphic,
                .page = page,
                .rect = paint.rect,
                .vertical = layout.VerticalGeometry.fromRect(paint.rect),
                .scroll_y = options.scroll_y,
            } });
            decorated = true;
        }
        if (item.orthogonal_overlay) |paint| {
            if (item.hidden_box_paint) return error.UnsupportedClipPathGeometry;
            try addEvent(&events, allocator, instances.count, .{ .orthogonal_overlay = .{ .geometry = paint, .id = box.id, .scroll = options.scroll_y } });
            decorated = true;
        }
        const owned_clip = item.line_scroll_clip;
        if (owned_clip) |owned| {
            if (close_rounded or options.scroll_y != 0 or item.opacity != 1 or item.underline or item.inline_underline != null or
                item.background_color != null or box.actionable or box.continuations != null or box.line_count != 1 or
                owned.port_slot >= box_index or box.visible == null or fonts == null)
                return error.UnsupportedOwnedScrollGlyphClip;
            const host = input.boxes[owned.port_slot];
            const r = owned.viewport;
            const h = host.geometry.horizontal orelse return error.UnsupportedOwnedScrollGlyphClip;
            const v = layout.VerticalGeometry{ .y_64 = r.y, .height_64 = r.h };
            if (host.source_node >= item.source_node or r.w == 0 or r.h == 0 or r.x != h.x_px64 or r.w != h.width_px64 or
                !std.meta.eql(h.project(v), host.geometry.rect) or host.geometry.visible == null or
                !sameVerticalVisiblePort(host.geometry, options) or host.border_width != 0 or host.border_edges != null or
                host.geometry.actionable or host.hidden_box_paint or host.opacity != 1)
                return error.UnsupportedOwnedScrollGlyphClip;
            var glyph_clip: ScrollGlyphClip = .{ .box = .{ r.x, r.y, r.w, r.h } };
            if (!cascade.PaintRadius.squareAll(host.radii)) {
                // Use the same device-snapped boundary and collision scaling
                // as this PRE's painted border-box contour. With border=0
                // that contour is also the actual padding edge used to clip.
                const b = host.geometry.rect;
                const used = try cascade.PaintRadius.resolve(host.radii, @floatFromInt(b.width), @floatFromInt(b.height));
                for (used) |corner| if (corner.x != used[0].x or corner.y != used[0].x)
                    return error.UnsupportedOwnedScrollGlyphClip;
                if (used[0].x <= 0 or r.y % 64 != 0 or r.h % 64 != 0)
                    return error.UnsupportedOwnedScrollGlyphClip;
                glyph_clip = .{ .box = .{ b.x * 64, b.y * 64, b.width * 64, b.height * 64 }, .radius = used[0].x };
            }
            if (page.retained_wide_pre_bands.at(box_index)) |band| {
                if (band.port_slot != owned.port_slot or band.port_node != host.source_node or
                    band.node != item.source_node or band.node != box.id or band.rank != item.paint_order or
                    close_rounded or scale_plan.depth != 0 or item.hidden_box_paint or !cascade.PaintRadius.squareAll(item.radii))
                    return error.UnprovedWidePreBand;
                const attach = intake.SourceAttachmentForPaint;
                const device = try intake.OwnedWidePreBand.place(band, try attach.usedRect(box), .{ .x = r.x, .y = r.y, .width = r.w, .height = r.h }, host.geometry.rect, glyph_clip.radius, options);
                // The exact band already knows it never touches the
                // rounded sections. Emit it before this row's true glyph
                // clip so the native writer can prove the prior substrate.
                try addEvent(&events, allocator, instances.count, .{ .wide_pre_band = .{ .own = band, .device = device } });
            }
            try addScopeEvent(&events, allocator, instances.count, .{ .open_scroll_glyph_clip = glyph_clip }, scopeOwner(.glyph_clip, owned.port_slot, host));
            decorated = true;
        }
        for (try view.document.lineRange(box_index)) |line| {
            if (owned_clip != null and line.font == null) return error.UnsupportedOwnedScrollGlyphClip;
            const top = @as(i64, line.rect.y) - @as(i64, options.scroll_y);
            if (top >= options.height or top + line.rect.height <= 0) continue;
            const line_text = label[line.byte_start..line.byte_end];
            if (item.underline and !item.hidden_box_paint) {
                const font = line.font orelse return error.UnboundTextDecoration;
                const registered = fonts orelse return error.UnboundTextDecoration;
                const underline_color = item.underline_color orelse cascade.UnderlineInk{ .rgba = item.color orelse return error.UnsupportedTextDecorationColor };
                if (!underline_color.isTransparent())
                    try addUnderline(&events, allocator, instances.count, registered, font, line_text, options.scroll_y, underline_color, item.underline_offset, item.underline_thickness);
                decorated = true;
            }
            if (item.inline_underline) |run| if (line.byte_start <= run.start and run.end <= line.byte_end) {
                const font = line.font orelse return error.UnboundTextDecoration;
                const registered = fonts orelse return error.UnboundTextDecoration;
                if (!run.color.isTransparent())
                    try addInlineUnderline(&events, allocator, instances.count, registered, page, box_index, font, label, line.byte_end, run, options.scroll_y);
                decorated = true;
            };
            var cursor: usize = 0;
            while (cursor < line_text.len) {
                const offset = cursor;
                const byte = line_text[cursor];
                const direct = page.unicodeGlyphAt(box_index, line.byte_start + offset);
                const substitute = page.asciiGlyphSubstitute(box_index, line.byte_start + offset);
                if (substitute != null and (direct != null or byte < '!' or byte > '~' or line.font == null))
                    return error.InvalidTrustedGlyph;
                if (byte >= 0x80 and direct == null) return error.UnboundTrustedUnicodeGlyph;
                const size = if (direct) |d| d.byte_len else 1;
                if (size == 0 or size > line_text.len - cursor) return error.InvalidTrustedUnicodeSpan;
                cursor += size;
                if (byte == ' ') continue;
                const color = if (page.textColorAt(box_index, line.byte_start + offset)) |rgb| colorOf(rgb) else if (control) white else if (page.fallback_text_color) |rgb| colorOf(rgb) else ink;
                if (color[3] == 0) continue;
                if (line.font) |font| {
                    if (fonts == null) return error.TrustedFontBindingMissing;
                    drew_latin = drew_latin or direct != null;
                    if (direct) |glyph| switch (glyph.source) {
                        .ascii_base_mark_pair => {
                            if (font.face_id != native_text.ahem_face_id) return error.InvalidTrustedUnicodeSpan;
                            drew_canonical_ahem = true;
                        },
                        .captured_latin_ligature => {
                            if (fonts.?.captured == null or glyph.fallback_face_id != null or
                                glyph.byte_len < 2 or glyph.byte_len > 4)
                                return error.InvalidTrustedUnicodeSpan;
                            for (line_text[offset..cursor]) |c| if (!std.ascii.isAlphabetic(c)) return error.InvalidTrustedUnicodeSpan;
                            drew_captured_clusters = true;
                        },
                        .captured_latin_scalar => {
                            if (fonts.?.captured == null or glyph.fallback_face_id != null or glyph.byte_len < 2)
                                return error.InvalidTrustedUnicodeSpan;
                            _ = std.unicode.utf8Decode(line_text[offset..cursor]) catch return error.InvalidTrustedUnicodeSpan;
                            drew_captured_clusters = true;
                        },
                        .scalar => {},
                    };
                    if (direct) |glyph| {
                        if (glyph.fallback_face_id) |id| drew_punctuation_fallback = id;
                    }
                    if (direct != null and direct.?.source == .scalar) {
                        const cp = std.unicode.utf8Decode(line_text[offset..cursor]) catch return error.InvalidTrustedUnicodeSpan;
                        drew_direct_punctuation = drew_direct_punctuation or cascade.directPunctuation(cp) != null;
                        if (direct.?.fallback_face_id == null and fonts.?.stock == null and fonts.?.captured == null and
                            (cp == 0x401 or cp == 0x451 or (cp >= 0x410 and cp <= 0x44f)))
                            drew_isolated_cyrl = true;
                    }
                    try addEvent(&events, allocator, instances.count, .{ .glyph = .{
                        .face_id = if (direct) |glyph| glyph.fallback_face_id orelse page.inlineGlyphFace(box_index, line.byte_start + offset, font.face_id) else page.inlineGlyphFace(box_index, line.byte_start + offset, font.face_id),
                        .font_px = page.inlineGlyphSize(box_index, line.byte_start + offset, font.font_px),
                        .x_64 = page.glyphX64(box_index, line.byte_start + offset),
                        .x_sub64 = page.glyphDrawSub64(box_index, line.byte_start + offset),
                        .y_64 = font.baseline_64 - @as(i64, options.scroll_y) * 64 - page.inlineGlyphRaise(box_index, line.byte_start + offset),
                        .byte = byte,
                        .glyph_id = if (direct) |d| d.glyph_id else substitute,
                        .color = color,
                    } });
                    continue;
                }
                if (fonts != null or direct != null) return error.LegacyGlyphInTrustedFontProfile;
                try instances.push(.{
                    .kind = @backingInt(Kind.glyph),
                    .flags = Instance.packGlyphCodepoint(byte) | Instance.FLAG_CLIP_ENABLED,
                    .rect = .{
                        float(line.rect.x + @as(u32, @intCast(offset)) * options.cell_width),
                        @as(f32, @floatFromInt(top)),
                        float(options.cell_width),
                        float(line.rect.height),
                    },
                    .clip_rect = clip,
                    .fill_rgba = color,
                    .node_id = box.id,
                });
            }
        }
        if (owned_clip) |owned| try addScopeEvent(&events, allocator, instances.count, .close_scroll_glyph_clip, scopeOwner(.glyph_clip, owned.port_slot, input.boxes[owned.port_slot]));
        if (item.outline) |outline| {
            if (!cascade.PaintRadius.squareAll(item.radii) or box.horizontal != null or item.control)
                return error.UnsupportedOutlinePaint;
            try paintOutline(&events, allocator, instances.count, box, outline, options.scroll_y);
            decorated = true;
        }
        if (item.opacity != 1)
            try addScopeEvent(&events, allocator, instances.count, .close_group, scopeOwner(.opacity, box_index, item));
        if (close_rounded) {
            const clip_slot = item.rounded_svg_text_owner.?;
            if (clip_slot >= input.boxes.len) return error.UnsupportedRoundedSvgOwner;
            try addScopeEvent(&events, allocator, instances.count, .close_group, scopeOwner(.rounded_svg, clip_slot, input.boxes[clip_slot]));
            pending_rounded_label = null;
        }
    }
    try owner_cursor.finish(owners);
    try scale_plan.step(&events, allocator, instances.count, scale_groups, painted.len);
    if (scale_plan.depth != 0 or scale_plan.next != scale_groups.len) return error.UnprovedScalePaintInterval;
    if (pending_rounded_label != null) return error.UnsupportedRoundedSvgOwner;
    barriers.finish() catch return error.UnsupportedBackdropFilterPaint;
    // A retained visible wide stroke may not disappear during clip,
    // draw-event selection, grouping, or conversion to a legacy emitter.
    for (page.retained_wide_strokes.data[0..page.retained_wide_strokes.count]) |*expected| {
        var uses: usize = 0;
        for (events.items) |event| {
            if (event.material == .svg and event.material.svg.wide_stroke == expected) uses += 1;
        }
        if (uses != @intFromBool(expected.visible_initial_ink)) return error.UnprovedWideStrokeOwner;
    }
    for (page.retained_wide_pre_bands.items[0..page.retained_wide_pre_bands.count]) |*expected| {
        var count_pre: usize = 0;
        for (events.items) |event| {
            if (event.material == .wide_pre_band and event.material.wide_pre_band.own == expected) count_pre += 1;
        }
        if (count_pre != 1) return error.UnprovedWidePreBand;
    }
    if (owned_bgra) |draft| {
        if (draft.evidence != null or action_count != 0 or execution != null or svg_replay != null or
            capsule_replay != null or literal_scope != null or opaque_scope != null)
            return error.UnsupportedOwnedBurinSource;
        const same_fonts = fonts orelse return error.UnsupportedOwnedBurinSource;
        draft.evidence = try owned_form_paint_projection.stage(backing, draft.revision, options.width, options.height, canvas_color,
            instances.storage[0..instances.count], events.items, same_fonts);
    }
    var svg: std.Io.Writer.Allocating = .init(allocator);
    defer svg.deinit();
    if (fonts != null or decorated) {
        try writeNativePaintSvg(&svg.writer, allocator, options, canvas_color, instances.storage[0..instances.count], events.items, fonts, svg_replay);
        if (capsule_replay) |replay| replay.result =
            completedRootCapsule(events.items, instances.count, options, replay.expected, replay.query) catch null;
    } else {
        try burin.svg_export.writeSvg(&svg.writer, options.width, options.height, canvas_color, instances.storage[0..instances.count]);
    }
    // The host separately envelopes these exact native paint bytes with an
    // observed wire lease. No actions, extent or completed CSS certificate
    // ever leave the provisional painter branch.
    if (page.pending_responsive_aperture) return output.writeAll(svg.written());
    const CertificationJson = struct {
        scope: []const u8,
        source_sha256: []const u8,
        document_sha256: []const u8,
        rules_examined: usize,
        container_frame: @FieldType(Certification, "container_frame") = null,
        rules_discarded_invalid_selector: ?usize = null,
        rules_proven_absent: usize,
        rules_requiring_type_absence: ?usize,
        rules_requiring_datetime_host_absence: ?usize = null,
        rules_requiring_attribute_name_absence: ?usize = null,
        rules_requiring_initial_pointer_absence: ?usize,
        selector_branches_pruned_for_initial_pointer: ?usize,
        rules_requiring_initial_press_absence: ?usize,
        selector_branches_pruned_for_initial_press: ?usize,
        initial_pointer_outside: ?bool,
        initial_focus_absent: ?bool = null,
        rules_requiring_initial_focus_absence: ?usize = null,
        rules_admitted: usize,
        exact_compact_rules: usize,
        custom_declarations_examined: usize,
        custom_declarations_retained: usize,
        absent_rule_numbers: []const usize,
        absent_rule_offsets: []const usize,
        absent_trace_truncated: bool,
        fixed_scroll_declarations: ?usize,
        static_cursor_declarations: ?usize,
        stock_touch_scroll_declarations: ?usize,
        stock_gecko_appearance_declarations: ?usize,
        stock_gecko_selection_declarations: ?usize,
        initial_transition_declarations: ?usize,
        initial_user_select_declarations: ?usize,
    };
    var rule_numbers: [32]usize = undefined;
    var rule_offsets: [32]usize = undefined;
    const certificate: ?CertificationJson = if (page.certification) |*proof| value: {
        const trace = proof.absentTrace();
        for (trace, 0..) |row, i| {
            rule_numbers[i] = row.index;
            rule_offsets[i] = row.offset;
        }
        break :value .{ .scope = proof.scope, .source_sha256 = &proof.source_sha256, .document_sha256 = &proof.document_sha256, .rules_examined = proof.rules_examined, .container_frame = proof.container_frame, .rules_discarded_invalid_selector = if (proof.rules_discarded_invalid_selector == 0) null else proof.rules_discarded_invalid_selector, .rules_proven_absent = proof.rules_proven_absent, .rules_requiring_type_absence = if (proof.rules_requiring_type_absence == 0) null else proof.rules_requiring_type_absence, .rules_requiring_datetime_host_absence = if (proof.rules_requiring_datetime_host_absence == 0) null else proof.rules_requiring_datetime_host_absence, .rules_requiring_attribute_name_absence = if (proof.rules_requiring_attribute_name_absence == 0) null else proof.rules_requiring_attribute_name_absence, .rules_requiring_initial_pointer_absence = if (proof.rules_requiring_initial_pointer_absence == 0) null else proof.rules_requiring_initial_pointer_absence, .selector_branches_pruned_for_initial_pointer = if (proof.selector_branches_pruned_for_initial_pointer == 0) null else proof.selector_branches_pruned_for_initial_pointer, .rules_requiring_initial_press_absence = if (proof.rules_requiring_initial_press_absence == 0) null else proof.rules_requiring_initial_press_absence, .selector_branches_pruned_for_initial_press = if (proof.selector_branches_pruned_for_initial_press == 0) null else proof.selector_branches_pruned_for_initial_press, .initial_pointer_outside = if (proof.initial_pointer_outside) true else null, .initial_focus_absent = if (proof.rules_requiring_initial_focus_absence != 0) proof.initial_focus_absent else null, .rules_requiring_initial_focus_absence = if (proof.rules_requiring_initial_focus_absence != 0) proof.rules_requiring_initial_focus_absence else null, .rules_admitted = proof.rules_admitted, .exact_compact_rules = proof.exact_compact_rules, .custom_declarations_examined = proof.custom_declarations_examined, .custom_declarations_retained = proof.custom_declarations_retained, .absent_rule_numbers = rule_numbers[0..trace.len], .absent_rule_offsets = rule_offsets[0..trace.len], .absent_trace_truncated = trace.len != proof.rules_proven_absent, .fixed_scroll_declarations = if (proof.fixed_scroll_declarations == 0) null else proof.fixed_scroll_declarations, .static_cursor_declarations = if (proof.static_cursor_declarations == 0) null else proof.static_cursor_declarations, .stock_touch_scroll_declarations = if (proof.stock_touch_scroll_declarations == 0) null else proof.stock_touch_scroll_declarations, .stock_gecko_appearance_declarations = if (proof.stock_gecko_appearance_declarations == 0) null else proof.stock_gecko_appearance_declarations, .stock_gecko_selection_declarations = if (proof.stock_gecko_selection_declarations == 0) null else proof.stock_gecko_selection_declarations, .initial_transition_declarations = if (proof.initial_transition_declarations == 0) null else proof.initial_transition_declarations, .initial_user_select_declarations = if (proof.initial_user_select_declarations == 0) null else proof.initial_user_select_declarations };
    } else null;
    try std.json.Stringify.value(.{
        .schema = "zig-styled-browser/1",
        .generation = generation,
        .viewport = .{ .width = options.width, .height = options.height },
        .body_geometry = page.body_geometry,
        .typography = @as(?[]const u8, if (drew_captured_clusters) "trusted-capture-source-cluster-unhinted/1" else if (fonts != null and fonts.?.captured != null) "trusted-capture-ascii-single-scalar-unhinted/1" else if (drew_canonical_ahem) "trusted-ahem-canonical-cluster-unhinted/1" else if (drew_punctuation_fallback) |face_id| (if (face_id == native_text.punctuation_symbols_id) "trusted-noto-symbols2-punctuation-fallback-unhinted/1" else "trusted-noto-math-punctuation-fallback-unhinted/1") else if (drew_direct_punctuation) "trusted-noto-ltr-punctuation-unhinted/1" else if (drew_isolated_cyrl) "trusted-noto-cyrl-isolated-unhinted/1" else if (drew_latin) "trusted-noto-latin-unhinted/1" else if (fonts != null) "trusted-noto-ascii-unhinted/1" else null),
        .compositing = @as(?[]const u8, if (decorated) "ordered-border-and-leaf-opacity/1" else null),
        .actions = actions[0..action_count],
        .certificate = certificate,
        .svg = svg.written(),
    }, .{ .emit_null_optional_fields = false }, output);
}

const OutlinePlacement = struct {
    face_id: u32,
    font_px: f64,
    x_64: u32,
    x_sub64: u16 = 0,
    y_64: i64,
    byte: u8,
    glyph_id: ?u16 = null,
    color: [4]f32,
};
fn verifyBackdropBarrier(item: intake.StyledBox, options: layout.Options, canvas_color: [4]f32, filter: cascade.BackdropFilter, prefix: []const Instance) bool {
    const effect = switch (filter) {
        .none => return false,
        .blur_saturate => |v| v,
    };
    const box = item.geometry;
    if (options.scroll_y != 0 or item.hidden_box_paint or canvas_color[3] != 1 or
        box.horizontal != null or box.precise != null or box.visible == null or
        !std.meta.eql(box.rect, box.visible.?)) return false;
    const region: backdrop_witness.Rect = .{
        .left = @intCast(box.rect.x),
        .top = @intCast(box.rect.y),
        .right = @intCast(box.rect.x + box.rect.width),
        .bottom = @intCast(box.rect.y + box.rect.height),
    };
    if (prefix.len > 33) return false;
    var prior: [33]backdrop_witness.Draw = undefined;
    for (prefix, prior[0..prefix.len]) |draw, *out| {
        if (draw.kind != @backingInt(Kind.rect) or draw.flags != 0 or draw.border_width != 0 or
            draw.shadow_rgba[3] != 0 or draw.shadow_blur != 0)
            return false;
        for (draw.radii) |radius| if (radius != 0) return false;
        for (draw.rect) |v_| if (!std.math.isFinite(v_) or @trunc(v_) != v_ or
            v_ < 0 or v_ > @as(f32, @floatFromInt(layout.max_viewport_axis)))
            return false;
        const bounds: backdrop_witness.Rect = .{
            .left = @intFromFloat(draw.rect[0]),
            .top = @intFromFloat(draw.rect[1]),
            .right = @intFromFloat(draw.rect[0] + draw.rect[2]),
            .bottom = @intFromFloat(draw.rect[1] + draw.rect[3]),
        };
        const c = draw.fill_rgba;
        out.* = if (c[3] == 1) .{ .opaque_integer_rect = .{
            .bounds = bounds,
            .ink = .{ @intFromFloat(@round(c[0] * 255)), @intFromFloat(@round(c[1] * 255)), @intFromFloat(@round(c[2] * 255)) },
        } } else .{ .unproved = bounds };
    }
    return backdrop_witness.provesIdentity(.{
        .sample_domain = region,
        .initial_canvas = .{ @intFromFloat(@round(canvas_color[0] * 255)), @intFromFloat(@round(canvas_color[1] * 255)), @intFromFloat(@round(canvas_color[2] * 255)) },
        .prior = prior[0..prefix.len],
        .exact_order_and_root = true,
        // The filter's spec mirrors the clipped, transformed border box.
        // Scope above admits only an unclipped, untransformed integer box.
        .edge = .uniform_preserving_extend,
        .layout_and_stacking_retained = true,
        .saturation_identity = effect.saturation == 1,
    });
}

const RootUniformBackdrop = struct {
    owner: u32,
    width: u32,
    height: u32,
    ink: uniform_backdrop.Rgb,
};

fn prepareRootUniformBackdrop(page: *const intake.Frame, item: intake.StyledBox, options: layout.Options, filter: cascade.BackdropFilter) !RootUniformBackdrop {
    const fail = error.UnsupportedBackdropFilterPaint;
    const source = page.canvas_color orelse return fail;
    const box = item.geometry;
    const visible = box.visible orelse return fail;
    const op = switch (filter) {
        .none => return fail,
        .blur_saturate => |v| v,
    };
    // Native crop owns all of the top edge of the root viewport. This
    // does not generalize to translated/inset SVG or arbitrary clip paths.
    // Initial prefix is the actual propagated opaque root canvas; the
    // caller checked that both live paint queues are empty at owner 0.
    if (source.a != 255 or page.body_paint != null or options.scroll_y != 0 or page.backdrops.count != 1 or
        page.backdrops.entries[0].owner != item.source_node or item.source_node == 0 or
        item.hidden_box_paint or item.opacity != 1 or item.control or item.intrinsic_overlay or
        box.actionable or box.horizontal != null or box.precise != null or box.visible_precise != null or
        box.continuations != null or box.visible_text_overflow or
        !std.meta.eql(visible, box.rect) or visible.x != 0 or visible.y != 0 or
        visible.width == 0 or visible.width != options.width or visible.height == 0 or visible.height > 64 or
        visible.height > options.height or !cascade.PaintRadius.squareAll(item.radii) or
        (if (item.border_edges) |edges|
            page.isolated_initial_backdrop != item.source_node or !std.meta.eql(edges.widths(), layout.Insets{})
        else
            false) or item.border_width != 0 or item.outline != null or item.exterior_shadow != null or item.inset_shadow != null)
    {
        if (page.isolated_initial_backdrop != null)
            std.debug.print("Archive actual sticky reader initial owner={d} sourceColor={any} body={any} box={any} border={any} radii={any} opacity={d} background={any}\n", .{ item.source_node, source, page.body_paint, box, item.border_edges, item.radii, item.opacity, item.background_color });
        return fail;
    }
    return .{
        .owner = item.source_node,
        .width = visible.width,
        .height = visible.height,
        .ink = uniform_backdrop.filteredConstant(.{ source.r, source.g, source.b }, op.sigma_px, op.saturation) catch return fail,
    };
}

// At the real reader position, prove that every already-emitted
// command is below the mirrored crop. A spatially uniform opaque color
// after the authored effect is an identity only if its RGB is unchanged.
noinline fn verifySeparatedUniformBackdrop(page: *const intake.Frame, item: intake.StyledBox, options: layout.Options, effect: cascade.BackdropFilter, instances: []const Instance, events: []const PaintEvent, fonts: ?*const TrustedFonts) bool {
    const filtered = prepareRootUniformBackdrop(page, item, options, effect) catch return false;
    const source = page.canvas_color orelse return false;
    if (!std.meta.eql(filtered.ink, [3]u8{ source.r, source.g, source.b })) return false;
    const aperture = @import("separated_static_backdrop.zig");
    for (instances) |inst| {
        const y = inst.rect[1];
        const h = inst.rect[3];
        if (inst.kind != @backingInt(Kind.rect) or inst.flags != 0 or inst.shadow_blur != 0 or inst.shadow_rgba[3] != 0 or
            !std.math.isFinite(h) or h <= 0 or !aperture.belowCrop(filtered.height, y, 1))
        {
            std.debug.print("Archive sticky original earlier rect kind={d} flags={d} y={d} h={d} clip={d}\n", .{ inst.kind, inst.flags, y, h, filtered.height });
            return false;
        }
    }
    for (events) |event| {
        const above: f64 = switch (event.material) {
            .glyph => |g| value: {
                const provider = (fonts orelse return false).provider();
                const support = provider.archive_ink_vertical_support orelse return false;
                const hull = support(provider.ctx, g.face_id, g.font_px) orelse return false;
                break :value @as(f64, @floatFromInt(g.y_64 - @as(i64, hull[0]))) / 64;
            },
            .svg => |svg| value: {
                // Ordinary native SVG emits a closed nested viewport.
                // Other graphical owners are not substitutes for this
                // proof, even if their declarative box looks disjoint.
                if (svg.scroll_y != 0 or svg.positioned_clip != null or svg.graphic.rounded_clip_owner != null or
                    svg.inline_strut or svg.graphic.cover)
                {
                    std.debug.print("Archive sticky original nonordinary prior SVG rect={any}\n", .{svg.rect});
                    return false;
                }
                if (svg.graphic.owned_inline_root_clip) {
                    if (svg.graphic.exact_block_viewport) return false;
                    const h = svg.horizontal orelse return false;
                    const vp = svg_viewport_geometry.exactBlockViewport(.{
                        .x = h.x_px64,
                        .y = svg.vertical.y_64,
                        .width = h.width_px64,
                        .height = svg.vertical.height_64,
                    }, false, false) catch return false;
                    const clip_box = svg_viewport_geometry.inlineRootHostClip(vp) catch return false;
                    break :value @as(f64, @floatFromInt(clip_box.y)) / 64;
                }
                break :value @as(f64, @floatFromInt(svg.vertical.y_64)) / 64;
            },
            .conic => |c| value: {
                if (c.scroll != 0) return false;
                const ap = c.paint.aperture orelse return false;
                break :value @floatFromInt(ap.crop.y);
            },
            .rounded => |r| r.outer.y,
            .same_owner_cta_fill => |p| @floatFromInt(p.contour.y),
            .same_owner_rounded_inset => |p| @floatFromInt(p.outer.y),
            .border => |p| @as(f64, @floatFromInt(@min(p.points[0].y, p.points[1].y, p.points[2].y, p.points[3].y))) / 64,
            else => {
                std.debug.print("Archive sticky original earlier unproved command {s}\n", .{@tagName(event.material)});
                return false;
            },
        };
        if (!aperture.belowCrop(filtered.height, above, 1)) {
            std.debug.print("Archive sticky original earlier command {s}: support y={d} clip={d}\n", .{ @tagName(event.material), above, filtered.height });
            return false;
        }
    }
    return true;
}

const PaintPoint = struct { x: i64, y: i64 };
const PaintEdge = struct { width: u32, color: [4]f32, style: cascade.BorderStyle = .solid, current_color: bool = false };
const BorderPolygon = struct { points: [4]PaintPoint, color: [4]f32 };
const PatternRect = struct { x: i64, y: i64, w: i64, h: i64, color: [4]f32, dotted: bool = false };
const Underline = struct { x_64: u32, y: i64, width_64: u32, thickness: u32, color: cascade.UnderlineInk };
const OwnedPositionedSvgClip = struct {
    device: svg_viewport_geometry.Rect64,
    slot: usize,
    source: capsule_paint_owner.Identity,
};

const SvgPaint = struct {
    wide_stroke: ?*const intake.RetainedWideStroke.Entry = null,
    graphic: intake.SvgGraphic,
    page: *const intake.Frame,
    rect: layout.Rect,
    vertical: layout.VerticalGeometry,
    horizontal: ?layout.HorizontalGeometry = null,
    inline_strut: bool = false,
    positioned_clip: ?OwnedPositionedSvgClip = null,
    scroll_y: u32,
};
const OrderedPlate = struct { bounds: backdrop_witness.Rect, ink: intake.NativeOrderedPlate };
const ScrollGlyphClip = struct { box: [4]u32, radius: f64 = 0 };
const WidePreBand = struct { own: *const intake.OwnedWidePreBand.Source, device: intake.OwnedWidePreBand.Placed };
const SignedScaleSvg = struct {
    page: *const intake.Frame,
    graphic: intake.SvgGraphic,
    rect: cascade.ScalePaint.Rect,
    overflow: cascade.ScalePaint.VectorOverflow,
};
const PaintMaterial = union(enum) {
    open_scale_group: *const cascade.ScalePaint.Group,
    close_scale_group: *const cascade.ScalePaint.Group,
    signed_scale_solid: struct { rect: cascade.ScalePaint.Rect, rgba: [4]u8 },
    signed_scale_svg: SignedScaleSvg,
    root_uniform_backdrop: RootUniformBackdrop,
    card_raster: struct {
        pixels: []const [4]u8,
        width: u16,
        height: u16,
        dest: layout.OwnedGridCard.Rect,
        scroll: u32,
        kind: intake.RasterOwner,
    },
    ordered_plate: OrderedPlate,
    wide_pre_band: WidePreBand,
    inline_band: struct { paint: cascade.StaticBackground.HorizontalBands.Paint, scroll: u32 },
    orthogonal_overlay: struct { geometry: intake.OrthogonalOverlay, id: u32, scroll: u32 },
    svg: SvgPaint,
    glyph: OutlinePlacement,
    border: BorderPolygon,
    pattern_rect: PatternRect,
    repeat_diagonal: struct { clip: layout.Rect, x: i64, y: i64, scroll: u32, tint: [4]f32 },
    owned_rgb8: struct { paint: intake.OwnedRgb8Background, page: *const intake.Frame },
    layered: intake.LayeredPaint,
    diagonal_linear: struct { paint: intake.DiagonalLinearPaint, page: *const intake.Frame },
    local_polygon: *const intake.LocalPolygonPaint,
    peel10: *const intake.CalibratedPeelPaint,
    svg_rect2: *const intake.SvgRectSource.Scope,
    integral_svg_mask: *const intake.SvgIntegralMaskPaint,
    conic: struct { paint: intake.ConicPaint, scroll: u32, id: usize },
    rounded: RoundedPaint,
    same_owner_rounded_inset: owned_rounded_inset.Coverage,
    same_owner_cta_fill: owned_rounded_inset.Pill,
    underline: Underline,
    open_rounded_svg_group: SvgPaint,
    open_scroll_glyph_clip: ScrollGlyphClip,
    close_scroll_glyph_clip,
    open_group: f64,
    close_group,
};
const PaintEvent = struct {
    before_rect: usize,
    material: PaintMaterial,
    owner: ?owned_effect_stream.Owner = null,

    fn scopeStep(e: PaintEvent) owned_effect_stream.Step {
        return switch (e.material) {
            .open_group => .{ .begin = .opacity },
            .open_rounded_svg_group => .{ .begin = .rounded_svg },
            .open_scroll_glyph_clip => .{ .begin = .glyph_clip },
            .close_scroll_glyph_clip => .{ .end = .glyph_clip },
            .close_group => .{ .end = null },
            else => .ordinary,
        };
    }
};

fn scopeOwner(kind: owned_effect_stream.Kind, slot: usize, item: intake.StyledBox) owned_effect_stream.Owner {
    return .{ .kind = kind, .slot = slot, .source_node = item.source_node, .geometry_id = item.geometry.id };
}

fn addScopeEvent(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, before_rect: usize, material: PaintMaterial, owner: owned_effect_stream.Owner) !void {
    const slot = events.items.len;
    try addEvent(events, allocator, before_rect, material);
    events.items[slot].owner = owner;
}

// Complete rank/member verification is intentionally outside the hot
// primitive queue. Source-owned local ink cannot transit the old
// pre-transform viewport-clipping path.
const ScalePaintPlan = struct {
    active: [cascade.ScalePaint.max_depth]u8 = undefined,
    depth: usize = 0,
    next: usize = 0,

    fn prepare(_: *ScalePaintPlan, page: *const intake.Frame, painted: []const usize, groups: []const cascade.ScalePaint.Group, scroll: u32) !void {
        var roster: [layout.max_blocks]cascade.ScalePaint.Owner = undefined;
        var claims: [layout.max_blocks]?u8 = @splat(null);
        for (page.boxes[0..painted.len], 0..) |box, i|
            roster[i] = .{ .box_slot = @intCast(i), .source_node = box.source_node, .geometry_id = box.geometry.id };
        for (groups) |group| if (!group.passive_action_scope) return error.UnprovedScalePaintAction;
        for (page.scale_paint.inks[0..page.scale_paint.ink_count]) |record| {
            const i = record.owner.box_slot;
            if (i >= painted.len or claims[i] != null or record.innermost_group >= groups.len or
                !std.meta.eql(roster[i], record.owner)) return error.UnprovedScalePaintOwner;
            claims[i] = record.innermost_group;
        }
        try cascade.ScalePaint.validateMembership(groups, painted, .{ .owners = roster[0..painted.len], .innermost = claims[0..painted.len] }, scroll);
    }

    fn step(self: *ScalePaintPlan, events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, anchor: usize, groups: []const cascade.ScalePaint.Group, rank: usize) !void {
        while (self.depth != 0 and groups[self.active[self.depth - 1]].end_rank == rank) {
            self.depth -= 1;
            try addEvent(events, allocator, anchor, .{ .close_scale_group = &groups[self.active[self.depth]] });
        }
        if (self.next < groups.len and groups[self.next].start_rank == rank) {
            if (self.depth == self.active.len) return error.UnprovedScalePaintInterval;
            try addEvent(events, allocator, anchor, .{ .open_scale_group = &groups[self.next] });
            self.active[self.depth] = @intCast(self.next);
            self.depth += 1;
            self.next += 1;
        }
    }
};

fn enqueueScaleInk(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, anchor: usize, page: *const intake.Frame, slot: usize, owned: *const cascade.ScalePaint.OwnedInk, groups: []const cascade.ScalePaint.Group, scroll: u32) !void {
    const item = page.boxes[slot];
    const box = item.geometry;
    // Each additional paint family needs its own coverage proof using
    // untransformed retained ink. Existing approximated clips, masks,
    // shadows, text atlases, and actions may not enter by omission.
    if (box.actionable or item.control or item.owned_intrinsic_action or item.intrinsic_overlay or item.programmatic_viewport_fixed or box.line_count != 0 or box.continuations != null or
        item.hidden_box_paint or item.same_owner_rounded_inset != null or item.rounded_svg_text_owner != null or item.line_scroll_clip != null or
        item.native_plate != null or item.outline != null or item.inset_shadow != null or item.exterior_shadow != null or item.border_image != null or
        item.inline_bands != null or item.orthogonal_overlay != null or item.inline_underline != null or item.underline or item.column_rule != null or item.gap_rules != null or item.inline_svg_line != null or
        item.border_width != 0 or item.border_edges != null or !cascade.PaintRadius.squareAll(item.radii) or item.background_clip != .border_box or
        item.control_group != null or page.background_svgs[slot] != null) return error.UnprovedScalePaintMaterial;
    for (page.card_rasters[0..page.card_raster_count]) |record| if (record.owner == slot) return error.UnprovedScalePaintMaterial;
    for (page.card_decorations[0..page.card_decoration_count]) |record| if (record.owner == slot) return error.UnprovedScalePaintMaterial;
    const group = groups[owned.innermost_group];
    const expected_opacity = if (group.owner.box_slot == slot) group.opacity orelse 1 else 1;
    if (item.opacity != expected_opacity) return error.UnprovedScalePaintMaterial;
    const rgba: ?[4]u8 = if (item.background_color) |rgb| .{ rgb.r, rgb.g, rgb.b, rgb.a } else null;
    if (!std.meta.eql(rgba, owned.ink.solid)) return error.UnprovedScalePaintMaterial;
    const rect = try cascade.ScalePaint.validateInk(owned.ink, scroll);
    if (rgba) |color| try addEvent(events, allocator, anchor, .{ .signed_scale_solid = .{ .rect = rect, .rgba = color } });
    const svg = page.svg_graphics[slot];
    if ((svg != null) != (owned.ink.vector != null)) return error.UnprovedScalePaintMaterial;
    if (svg) |graphic| {
        if (graphic.hosted_contain != null or graphic.cover or graphic.rounded_clip_owner != null or graphic.rounded_followed_by_label != null or
            graphic.owned_inline_root_clip or graphic.clipped_label_index != null or graphic.count == 0 or
            @as(usize, graphic.start) + graphic.count > page.svg_path_count)
            return error.UnprovedScalePaintMaterial;
        for (page.svg_paths[graphic.start..][0..graphic.count]) |path|
            if (path.vector_lab != null or path.shape_hint == .crisp_edges or
                (page.requires_native_svg_coverage and !path.shape_hint.antialiased()))
                return error.UnprovedScalePaintMaterial;
        try addEvent(events, allocator, anchor, .{ .signed_scale_svg = .{ .page = page, .graphic = graphic, .rect = rect, .overflow = owned.ink.vector.? } });
    }
}

const CapsuleWitness = struct {
    event_index: usize,
    before_rect: usize,
    fill: capsule_paint_owner.Candidate,
    viewport_clip: capsule_paint_owner.Rect,
};

// Call only from same-frame ordinary writer with both completed native
// streams (not on a convenient prefix). This classifies the opaque fill
// and its effective hard viewport clip; it does not attest overlap,
// earlier reads or suffix effects, device SVG placement, or filter scope.
fn completedRootCapsule(
    placed: []const PaintEvent,
    rect_count: usize,
    options: layout.Options,
    source: capsule_paint_owner.Identity,
    query: capsule_paint_owner.Rect,
) !CapsuleWitness {
    const clip: capsule_paint_owner.Rect = .{
        .l = 0,
        .t = 0,
        .r = std.math.cast(i32, options.width) orelse return error.UnprovedCapsuleOwner,
        .b = std.math.cast(i32, options.height) orelse return error.UnprovedCapsuleOwner,
    };
    var cursor: capsule_paint_owner.Cursor = .{};
    var scopes: owned_effect_stream.Cursor = .{};
    var witness: ?CapsuleWitness = null;
    for (placed, 0..) |event, i| {
        _ = try scopes.visit(i, event.before_rect, rect_count, event.scopeStep(), event.owner);
        try cursor.visit(event.before_rect, rect_count, switch (event.material) {
            .open_group, .open_rounded_svg_group => .begin_group,
            .close_group => .end_group,
            .open_scroll_glyph_clip => .begin_clip,
            .close_scroll_glyph_clip => .end_clip,
            else => .none,
        });
        if (event.material != .rounded) continue;
        const fill = event.material.rounded.capsule_candidate orelse continue;
        if (!std.meta.eql(fill.source, source)) continue;
        if (!cursor.root() or witness != null or !fill.covers(clip, query)) return error.UnprovedCapsuleOwner;
        witness = .{ .event_index = i, .before_rect = event.before_rect, .fill = fill, .viewport_clip = clip };
    }
    if (!cursor.root()) return error.UnprovedCapsuleOwner;
    try scopes.finish(placed.len);
    return witness orelse error.UnprovedCapsuleOwner;
}

const max_paint_events = max_instances + 6 * layout.max_blocks;

fn addEvent(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, before_rect: usize, material: PaintMaterial) !void {
    if (events.items.len >= max_paint_events) return error.PaintLimit;
    try events.append(allocator, .{ .before_rect = before_rect, .material = material });
}

fn addBackgroundSvg(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, before: usize, page: *const intake.Frame, box: usize, scroll: u32) !bool {
    const bg = page.background_svgs[box] orelse return false;
    switch (bg) {
        .owned_rgb8 => |paint| {
            const item = page.boxes[box];
            if (scroll != 0 or item.source_node != paint.owner or item.geometry.id != paint.owner or item.control or
                !std.meta.eql(item.geometry.rect, paint.rect) or item.geometry.continuations != null or
                !std.meta.eql(item.geometry.visible orelse return error.UnprovedOwnedRgb8Background, paint.rect) or
                item.geometry.actionable or !cascade.PaintRadius.squareAll(item.radii) or item.hidden_box_paint)
                return error.UnprovedOwnedRgb8Background;
            try addEvent(events, allocator, before, .{ .owned_rgb8 = .{ .paint = paint, .page = page } });
        },
        .diagonal_linear => |paint| {
            if (scroll != 0) return error.LayeredRasterLimit;
            try addEvent(events, allocator, before, .{ .diagonal_linear = .{ .paint = paint, .page = page } });
        },
        .layered => |paint| {
            if (scroll != 0) return error.LayeredRasterLimit;
            try addEvent(events, allocator, before, .{ .layered = paint });
        },
        .conic => |paint| try addEvent(events, allocator, before, .{ .conic = .{ .paint = paint, .scroll = scroll, .id = box } }),
        .svg => |image| try addEvent(events, allocator, before, .{ .svg = .{
            .graphic = image.graphic,
            .page = page,
            .rect = image.rect,
            .vertical = image.vertical orelse layout.VerticalGeometry.fromRect(image.rect),
            .scroll_y = scroll,
        } }),
        .diagonal => |pattern| {
            if (pattern.tint.a == 0) return false;
            try addEvent(events, allocator, before, .{ .repeat_diagonal = .{
                .clip = pattern.clip,
                .x = pattern.origin_x,
                .y = pattern.origin_y,
                .scroll = scroll,
                .tint = colorOf(pattern.tint),
            } });
        },
    }
    return true;
}

fn addInlineUnderline(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, fonts: *const TrustedFonts, page: *const intake.Frame, box_index: usize, original: layout.LineFont, label: []const u8, line_end: usize, run: intake.InlineUnderline, scroll: u32) !void {
    var partial = original;
    partial.x_64 = page.glyphX64(box_index, run.start);
    const right = if (run.end == line_end) original.x_64 + original.advance_64 else page.glyphX64(box_index, run.end);
    if (right <= partial.x_64) return error.UnsupportedInlineUnderlineScope;
    partial.advance_64 = right - partial.x_64;
    partial.face_id = page.inlineGlyphFace(box_index, run.start, original.face_id);
    // Validate the run against its own actual glyph binding. A uniform-size
    // face change at the fragment boundary is permitted; substitutions,
    // fallback, mixed-baseline and multiglyph interactions remain held.
    for (label[run.start..run.end], run.start..) |byte, at| {
        if (byte >= 0x80 or page.unicodeGlyphAt(box_index, at) != null or page.asciiGlyphSubstitute(box_index, at) != null or
            page.inlineGlyphRaise(box_index, at) != 0 or page.inlineGlyphSize(box_index, at, original.font_px) != original.font_px or
            page.inlineGlyphFace(box_index, at, original.face_id) != partial.face_id) return error.UnsupportedInlineUnderlineScope;
    }
    try addUnderline(events, allocator, index, fonts, partial, label[run.start..run.end], scroll, run.color, run.offset, run.thickness);
}

/// Bound automatic horizontal underline in the pinned font profile. Glyph
/// ink at the stroke is an unsupported skip-ink case, not a solid fallback.
fn addUnderline(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, fonts: *const TrustedFonts, font: layout.LineFont, text: []const u8, scroll: u32, color: cascade.UnderlineInk, offset: cascade.UnderlineLength, authored_thickness: cascade.UnderlineLength) !void {
    if ((offset == .px or authored_thickness == .px) and @mod(font.baseline_64, 64) != 0)
        return error.UnsupportedTextDecorationScope;
    const face = fonts.faceAt(font.face_id) orelse return error.UnboundTextDecoration;
    const unrounded = @max(1, font.font_px / 10);
    const thickness: u32 = switch (authored_thickness) {
        .auto => @intFromFloat(@floor(unrounded)),
        .px => |px| if (px > 0) @intCast(px) else return error.UnsupportedTextDecorationScope,
        .fractional_px => return error.UnsupportedTextDecorationScope,
    };
    const gap: i64 = switch (offset) {
        .auto => @intFromFloat(@ceil(unrounded / 2)),
        .px => |px| px,
        .fractional_px => return error.UnsupportedTextDecorationScope,
    };
    var scratch: [4096]native_text.Segment = undefined;
    var glyphs_seen: [95]bool = @splat(false);
    const scale = font.font_px / (@as(f64, @floatFromInt(face.metrics.units_per_em)) * 2);
    for (text) |ch| {
        if (ch < 0x20 or ch > 0x7e) return error.UnsupportedTextDecorationScope;
        if (glyphs_seen[ch - 0x20]) continue;
        glyphs_seen[ch - 0x20] = true;
        const segments = try face.outlines.glyphSegments(try face.glyph(ch), &scratch);
        for (segments) |segment| {
            // Quadratic curves lie in the convex hull of their endpoints and
            // control points; checking them all can only over-refuse.
            const lowest = switch (segment) {
                .move, .line => |p| p.y,
                .quad => |q| @min(q.control.y, q.end.y),
                .close => continue,
            };
            if (-@as(f64, @floatFromInt(lowest)) * scale >= @as(f64, @floatFromInt(gap)) - 0.75)
                return error.UnsupportedTextDecorationInkSkip;
        }
    }
    if (font.advance_64 == 0) return;
    const baseline = @divFloor(font.baseline_64 + 32, 64);
    const start = baseline + gap;
    if (start * 64 < font.top_64 or (start + thickness) * 64 > @as(i64, font.top_64) + font.line_height_64)
        return error.UnsupportedTextDecorationOverflow;
    try addEvent(events, allocator, index, .{ .underline = .{
        .x_64 = font.x_64,
        .y = baseline + gap - scroll,
        .width_64 = font.advance_64,
        .thickness = thickness,
        .color = color,
    } });
}

const RoundedContour = struct {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    radii: cascade.PaintRadius.Used,
    fn inner(c: RoundedContour, inset: layout.Insets) RoundedContour {
        const n: [4]f64 = .{ @floatFromInt(inset.top), @floatFromInt(inset.right), @floatFromInt(inset.bottom), @floatFromInt(inset.left) };
        const w = @max(0, c.w - n[1] - n[3]);
        const h = @max(0, c.h - n[0] - n[2]);
        var radii: cascade.PaintRadius.Used = undefined;
        for (c.radii, &radii, [4]usize{ 3, 1, 1, 3 }, [4]usize{ 0, 0, 2, 2 }) |outer, *r, row, col| {
            const rx = @max(0, outer.x - n[row]);
            const ry = @max(0, outer.y - n[col]);
            r.* = if (rx == 0 or ry == 0) .{} else .{ .x = rx, .y = ry };
        }
        return .{ .x = c.x + n[3], .y = c.y + n[0], .w = w, .h = h, .radii = cascade.PaintRadius.scaleCorners(radii, w, h) };
    }
    fn nonempty(c: RoundedContour) bool {
        return c.w > 0 and c.h > 0;
    }
};
const RoundedPaint = struct {
    outer: RoundedContour,
    inner: ?RoundedContour = null,
    color: [4]f32,
    // Private metadata carried by the actual native background fill.
    // No clip/source phase or full-paint authority from the emitter alone.
    capsule_candidate: ?capsule_paint_owner.Candidate = null,
};

fn addRounded(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, contour: RoundedContour, hole: ?RoundedContour, color: [4]f32) !void {
    if (!contour.nonempty()) return;
    try addEvent(events, allocator, index, .{ .rounded = .{ .outer = contour, .inner = if (hole) |p| if (p.nonempty()) p else null else null, .color = color } });
}
/// Mask exterior is excluded from hit testing. Equal adjacent coverage
/// values become nonoverlapping translucent scan runs in paint order.
fn paintExteriorMask(instances: *PaintQueue, rect: layout.Rect, shadow: @FieldType(cascade.BoxShadow, "exterior"), options: layout.Options) !bool {
    const blur: u32 = @intFromFloat(shadow.blur.magnitude);
    const mask = try ExteriorShadow.Mask.init(blur, rect.width, rect.height);
    const pad = mask.pad();
    const x: i32 = @intCast(rect.x);
    const y = @as(i32, @intCast(rect.y)) - @as(i32, @intCast(options.scroll_y));
    const w: i32 = @intCast(rect.width);
    const h: i32 = @intCast(rect.height);
    const sx = x + @as(i32, @intFromFloat(shadow.x.magnitude));
    const sy = y + @as(i32, @intFromFloat(shadow.y.magnitude));
    const xmin = @max(0, sx - pad);
    const ymin = @max(0, sy - pad);
    const xmax = @min(@as(i32, @intCast(options.width)), sx + w + pad);
    const ymax = @min(@as(i32, @intCast(options.height)), sy + h + pad);
    if (w == 0 or h == 0 or xmin >= xmax or ymin >= ymax) return false;
    if (@as(i64, xmax - xmin) * (ymax - ymin) > 128 * 1024) return error.UnsupportedExteriorBlur;
    const Run = struct { first: i32, end: i32, alpha: u8, instance: usize };
    var rows: [2][256]Run = undefined;
    var last_count: usize = 0;
    var row: usize = 0;
    const before = instances.count;
    var yy = ymin;
    while (yy < ymax) : (yy += 1) {
        var xx = xmin;
        var start = xx;
        var prior: u8 = 0;
        var count: usize = 0;
        var from: usize = 0;
        while (xx <= xmax) : (xx += 1) {
            const inside = xx >= x and xx < x + w and yy >= y and yy < y + h;
            const shade = if (inside or xx == xmax) @as(u8, 0) else ExteriorShadow.maskAlpha(shadow.color.a, mask.coverage(xx - sx, yy - sy, w, h));
            if (prior == shade) continue;
            if (prior != 0) {
                if (count == rows[row].len) return error.PaintLimit;
                const previous = rows[1 - row][0..last_count];
                while (from < previous.len and previous[from].first < start) : (from += 1) {}
                const matched = if (from < previous.len) previous[from] else null;
                const at = if (matched) |run| idx: {
                    if (run.first == start and run.end == xx and run.alpha == prior) {
                        instances.storage[run.instance].rect[3] += 1;
                        break :idx run.instance;
                    }
                    break :idx instances.count;
                } else instances.count;
                if (at == instances.count) try instances.pushRect(.{
                    .x = @intCast(start),
                    .y = @intCast(yy),
                    .width = @intCast(xx - start),
                    .height = 1,
                }, colorOf(.{ .r = 0, .g = 0, .b = 0, .a = prior }), 0);
                rows[row][count] = .{ .first = start, .end = xx, .alpha = prior, .instance = at };
                count += 1;
            }
            start = xx;
            prior = shade;
        }
        last_count = count;
        row = 1 - row;
    }
    return instances.count != before;
}

/// Difference of the padding rectangle and its offset, spread-adjusted
/// hole. The four stripes do not overlap, even under a translucent tint.
fn paintInsetBands(instances: *PaintQueue, id: u32, x: u32, y_64: u32, width: u32, height_64: u32, shadow: @FieldType(cascade.BoxShadow, "inset"), fill: cascade.Color, options: layout.Options) !bool {
    const unit = layout.subpixels_per_px;
    const wide: i64 = width;
    const high: i64 = height_64;
    const shift_x: i64 = shadow.x;
    const shift_y: i64 = @as(i64, shadow.y) * unit;
    const spread: i64 = shadow.spread;
    const l: u32 = @intCast(std.math.clamp(shift_x + spread, 0, wide));
    const r: u32 = @intCast(std.math.clamp(wide + shift_x - spread, l, wide));
    const t: u32 = @intCast(std.math.clamp(shift_y + spread * unit, 0, high));
    const b: u32 = @intCast(std.math.clamp(high + shift_y - spread * unit, t, high));
    const Band = struct { x: u32, y: u32, width: u32, height: u32 };
    const bands: [4]Band = if (l == r or t == b) .{
        .{ .x = 0, .y = 0, .width = width, .height = height_64 }, .{ .x = 0, .y = 0, .width = 0, .height = 0 }, .{ .x = 0, .y = 0, .width = 0, .height = 0 }, .{ .x = 0, .y = 0, .width = 0, .height = 0 },
    } else .{
        .{ .x = 0, .y = 0, .width = width, .height = t }, .{ .x = 0, .y = b, .width = width, .height = height_64 - b },
        .{ .x = 0, .y = t, .width = l, .height = b - t }, .{ .x = r, .y = t, .width = width - r, .height = b - t },
    };
    var precise = false;
    for (bands) |band| {
        if (band.width == 0 or band.height == 0) continue;
        const vertical: layout.VerticalGeometry = .{ .y_64 = y_64 + band.y, .height_64 = band.height };
        const region = vertical.toRect(x + band.x, band.width);
        if (layout.clipVertical(region, vertical.optional(), options.height, options.scroll_y)) |clip| {
            precise = precise or clip.precise != null;
            try instances.pushVerticalRect(clip.rect, clip.precise, colorOf(fill), id);
        }
    }
    return precise;
}

/// Match stock Chromium's pinned 8-bit premultiplied blend only when
/// the opaque authored background is directly underneath the full inset.
fn compositeStockOpaqueShadow(src: cascade.Color, backdrop: ?cascade.Color) ?cascade.Color {
    const dst = backdrop orelse return null;
    if (dst.a != 255) return null;
    return .{ .r = shadowChannel(src.r, dst.r, src.a), .g = shadowChannel(src.g, dst.g, src.a), .b = shadowChannel(src.b, dst.b, src.a) };
}

fn shadowChannel(src: u8, dst: u8, alpha: u8) u8 {
    const premultiplied = (@as(u32, src) * alpha + 127) / 255;
    const under = @as(u32, dst) * (256 - @as(u32, alpha)) / 256;
    return @intCast(premultiplied + under);
}

fn alphaBorderBackdrop(item: intake.StyledBox, background_image: bool) ?cascade.Color {
    if (background_image or item.background_clip != .border_box or item.inset_shadow != null) return null;
    const own = item.background_color orelse return null;
    return if (own.a == 255) own else null;
}
fn prepareOwnedRoundedInset(page: *const intake.Frame, boxes: []const intake.StyledBox, owner: usize, expected: intake.SameOwnerRoundedInset, options: layout.Options) !PaintMaterial {
    if (!expected.aperture.matches(options.width, options.height) or options.scroll_y != 0 or
        expected.parent_slot >= owner or owner >= boxes.len or owner >= page.result.boxes_written)
        return error.UnsupportedInsetShadowScope;
    const item = boxes[owner];
    const parent = boxes[expected.parent_slot];
    const b = item.geometry;
    const visible = b.visible orelse return error.UnsupportedInsetShadowScope;
    const vertical = b.precise orelse layout.VerticalGeometry.fromRect(b.rect);
    const visible_v = b.visible_precise orelse layout.VerticalGeometry.fromRect(visible);
    const horizontal = b.horizontal orelse layout.HorizontalGeometry{ .x_px64 = b.rect.x * 64, .width_px64 = b.rect.width * 64, .content_px64 = b.rect.width * 64 };
    if (item.control or parent.control or item.intrinsic_overlay or parent.intrinsic_overlay or item.hidden_box_paint or
        item.control_group != null or item.opacity != 1 or parent.opacity != 1 or item.outline != null or
        item.exterior_shadow != null or item.native_plate != null or item.programmatic_viewport_fixed or
        item.background_clip != .border_box or item.border_width != 0 or
        item.border_image != null or item.paint_sticky_inset_band or b.continuations != null or
        b.visible_text_overflow or !std.meta.eql(visible, b.rect) or !std.meta.eql(vertical, visible_v) or
        page.background_svgs[owner] != null or page.svg_graphics[owner] != null)
        return error.UnsupportedInsetShadowScope;
    if (item.border_edges) |edges| if (edges.top.width != 0 or edges.right.width != 0 or edges.bottom.width != 0 or edges.left.width != 0)
        return error.UnsupportedInsetShadowScope;
    const radius = item.radii[0].x;
    if (radius != .px or radius.px < 1 or radius.px > 32768 or radius.px != @trunc(radius.px))
        return error.UnsupportedInsetShadowScope;
    for (item.radii) |corner| if (!std.meta.eql(corner.x, radius) or !std.meta.eql(corner.y, radius))
        return error.UnsupportedInsetShadowScope;
    const rect: owned_rounded_inset.Px64 = .{ .x = horizontal.x_px64, .y = vertical.y_64, .width = horizontal.width_px64, .height = vertical.height_64 };
    try owned_rounded_inset.verifyPlacement(.{ .source = expected.source, .parent_source = expected.parent_source, .owner_slot = expected.owner_slot, .parent_slot = expected.parent_slot, .rank = expected.rank }, .{
        .placement = .{ .source = item.source_node, .parent_source = parent.source_node, .owner_slot = owner, .parent_slot = expected.parent_slot, .rank = item.paint_order },
        .parent_rank = parent.paint_order,
        .promoted = item.paint_order != parent.paint_order,
        .actionable = b.actionable or parent.geometry.actionable,
        .links_enabled = page.navigationHref(owner) != null,
        .scroll = options.scroll_y,
        .owner = rect,
        .visible = rect,
    });
    const clip: owned_rounded_inset.Px64 = .{ .x = 0, .y = 0, .width = options.width * 64, .height = options.height * 64 };
    if (expected.effect == .primary_fill) {
        if (item.inset_shadow != null) return error.UnsupportedInsetShadowScope;
        const bg = item.background_color orelse return error.UnsupportedInsetShadowScope;
        return .{ .same_owner_cta_fill = try owned_rounded_inset.provePill(rect, clip, @intFromFloat(radius.px), .{ .r = bg.r, .g = bg.g, .b = bg.b, .a = bg.a }) };
    }
    if (item.background_color != null) return error.UnsupportedInsetShadowScope;
    const inset = item.inset_shadow orelse return error.UnsupportedInsetShadowScope;
    return .{ .same_owner_rounded_inset = try owned_rounded_inset.prove(rect, clip, @intFromFloat(radius.px), .{ .r = inset.color.r, .g = inset.color.g, .b = inset.color.b, .a = inset.color.a }, inset.x, inset.y, 0, inset.spread) };
}

fn paintRoundedElement(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, item: intake.StyledBox, scroll: u32, background_image: bool) !bool {
    const box = item.geometry;
    const original = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    const control_paint = if (item.control_group != null) value: {
        const h = box.horizontal orelse return error.UnsupportedControlGroup;
        const left = (h.x_px64 + 32) / 64;
        const right = (h.x_px64 + h.width_px64 + 32) / 64;
        break :value original.snapRect(left, right - left);
    } else null;
    const v = if (control_paint) |snap|
        layout.VerticalGeometry.fromRect(snap)
    else
        original;
    const width: f64 = @floatFromInt((control_paint orelse box.rect).width);
    const height = @as(f64, @floatFromInt(v.height_64)) / 64;
    const contour: RoundedContour = .{
        .x = @floatFromInt((control_paint orelse box.rect).x),
        .y = @as(f64, @floatFromInt(v.y_64)) / 64 - @as(f64, @floatFromInt(scroll)),
        .w = width,
        .h = height,
        .radii = try cascade.PaintRadius.resolve(item.radii, width, height),
    };
    if (!contour.nonempty()) return false;
    const flat = cascade.PaintRadius.squareAll(item.radii);
    const edges: [4]PaintEdge = if (item.border_edges) |e| .{ paintEdge(e.top), paintEdge(e.right), paintEdge(e.bottom), paintEdge(e.left) } else @splat(.{
        .width = item.border_width,
        .color = if (item.border_color) |rgb| colorOf(rgb) else if (item.color) |rgb| colorOf(rgb) else ink,
    });
    const bounds: layout.Insets = .{ .top = edges[0].width, .right = edges[1].width, .bottom = edges[2].width, .left = edges[3].width };
    const report_padding = contour.inner(bounds);
    const report_content = report_padding.inner(item.used_padding);
    const before = events.items.len;
    const bg = item.background_color;
    if (hasAlphaBorder(edges)) {
        if (item.control_group != null) return error.UnsupportedAlphaBorderScope;
        // Only square endpoints; opposite background corners may curve.
        for (edges, 0..) |edge, side| {
            if (edge.width == 0) continue;
            const a = contour.radii[side];
            const z = contour.radii[(side + 1) % 4];
            if (a.x != 0 or a.y != 0 or z.x != 0 or z.y != 0) return error.UnsupportedAlphaBorderScope;
        }
        const fill = switch (item.background_clip) {
            .border_box => contour,
            .padding_box => report_padding,
            .content_box => report_content,
        };
        if (bg) |rgb| try addRounded(events, allocator, index, fill, null, colorOf(rgb));
        try paintIndependentEdges(events, allocator, index, box.rect, box.precise, scroll, edges, alphaBorderBackdrop(item, background_image));
        return events.items.len != before;
    }
    if (flat) {
        if (bg) |rgb| {
            const clip = if (item.control_group != null) contour else if (item.background_clip == .content_box) report_content else report_padding;
            try addRounded(events, allocator, index, clip, null, colorOf(rgb));
        }
        const sharp_rect = control_paint orelse box.rect;
        try paintIndependentEdges(events, allocator, index, sharp_rect, if (item.control_group != null) null else box.precise, scroll, edges, null);
        return events.items.len != before;
    }

    var visible_border: ?PaintEdge = null;
    var invisible_border = false;
    for (edges) |e| {
        if (e.width == 0) continue;
        switch (e.style) {
            .solid, .none, .hidden => {},
            .double => if (e.width >= 3) return error.UnsupportedRoundedBorderStyle,
            else => return error.UnsupportedRoundedBorderStyle,
        }
        if (e.color[3] == 0) {
            invisible_border = true;
            continue;
        }
        if (visible_border) |old| {
            if (!std.meta.eql(old.color, e.color)) return error.UnsupportedRoundedBorderSideColors;
        } else visible_border = e;
    }
    if (visible_border != null and invisible_border) return error.UnsupportedRoundedBorderTransparency;
    const fill_contour = switch (item.background_clip) {
        .border_box => contour,
        .padding_box => report_padding,
        .content_box => report_content,
    };
    if (visible_border) |edge| {
        // The existing opaque anti-alias seam optimization paints the
        // border under the inner contour. Translucent fill cannot reuse it.
        if (bg != null and bg.?.a != 255) return error.UnsupportedRoundedBorderTransparency;
        if (bg != null and item.background_clip != .content_box) {
            // Opaque ring plus opaque interior share one contour. Paint
            // under the adjacent inner boundary to avoid a false AA seam.
            try addRounded(events, allocator, index, contour, null, edge.color);
            try addRounded(events, allocator, index, report_padding, null, colorOf(bg.?));
        } else {
            try addRounded(events, allocator, index, contour, report_padding, edge.color);
            if (bg) |rgb| try addRounded(events, allocator, index, fill_contour, null, colorOf(rgb));
        }
    } else if (bg) |rgb| {
        const before_fill = events.items.len;
        try addRounded(events, allocator, index, fill_contour, null, colorOf(rgb));
        if (events.items.len == before_fill + 1) {
            const placed = &events.items[before_fill].material.rounded;
            var used_radii: [4][2]f64 = undefined;
            for (placed.outer.radii, &used_radii) |r, *out| out.* = .{ r.x, r.y };
            placed.capsule_candidate = capsule_paint_owner.Candidate.capture(
                .{ .node = item.source_node, .box_id = box.id },
                .{ placed.outer.x, placed.outer.y, placed.outer.w, placed.outer.h },
                used_radii,
                placed.color,
                item.opacity == 1 and item.background_clip == .border_box and !background_image and
                    item.inset_shadow == null and placed.inner == null and box.continuations == null,
            );
        }
    }
    return events.items.len != before;
}

fn writeArc(w: *std.Io.Writer, r: cascade.PaintRadius.Corner, x: f64, y: f64) !void {
    if (r.x == 0 or r.y == 0) {
        try w.print(" L{d:.6},{d:.6}", .{ x, y });
    } else {
        try w.print(" A{d:.6},{d:.6} 0 0 1 {d:.6},{d:.6}", .{ r.x, r.y, x, y });
    }
}
fn writeRoundedContour(w: *std.Io.Writer, c: RoundedContour) !void {
    const right = c.x + c.w;
    const bottom = c.y + c.h;
    const tl = c.radii[0];
    const tr = c.radii[1];
    const br = c.radii[2];
    const bl = c.radii[3];
    try w.print("M{d:.6},{d:.6} H{d:.6}", .{ c.x + tl.x, c.y, right - tr.x });
    try writeArc(w, tr, right, c.y + tr.y);
    try w.print(" V{d:.6}", .{bottom - br.y});
    try writeArc(w, br, right - br.x, bottom);
    try w.print(" H{d:.6}", .{c.x + bl.x});
    try writeArc(w, bl, c.x, bottom - bl.y);
    try w.print(" V{d:.6}", .{c.y + tl.y});
    try writeArc(w, tl, c.x + tl.x, c.y);
    try w.writeAll(" Z ");
}

fn paintEdge(edge: anytype) PaintEdge {
    return .{ .width = edge.width, .style = edge.style, .current_color = edge.current_color, .color = if (edge.color) |rgb| colorOf(rgb) else .{ 0, 0, 0, 0 } };
}

fn polygon(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, edge: PaintEdge, points: [4]PaintPoint) !void {
    if (edge.width > 0 and edge.color[3] != 0)
        try addEvent(events, allocator, index, .{ .border = .{ .points = points, .color = edge.color } });
}

const OutlineRect = struct {
    x0: i64,
    y0: i64,
    x1: i64,
    y1: i64,

    fn out(self: OutlineRect, amount: i64) OutlineRect {
        return .{ .x0 = self.x0 - amount, .y0 = self.y0 - amount, .x1 = self.x1 + amount, .y1 = self.y1 + amount };
    }
};

fn outlineRing(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, inner: OutlineRect, edge: PaintEdge) !void {
    const outer = inner.out(@as(i64, edge.width) * 64);
    // Place non-overlapping edge bands, with no diagonal seam.
    try polygon(events, allocator, index, edge, .{ .{ .x = outer.x0, .y = outer.y0 }, .{ .x = outer.x1, .y = outer.y0 }, .{ .x = outer.x1, .y = inner.y0 }, .{ .x = outer.x0, .y = inner.y0 } });
    try polygon(events, allocator, index, edge, .{ .{ .x = outer.x0, .y = inner.y1 }, .{ .x = outer.x1, .y = inner.y1 }, .{ .x = outer.x1, .y = outer.y1 }, .{ .x = outer.x0, .y = outer.y1 } });
    try polygon(events, allocator, index, edge, .{ .{ .x = outer.x0, .y = inner.y0 }, .{ .x = inner.x0, .y = inner.y0 }, .{ .x = inner.x0, .y = inner.y1 }, .{ .x = outer.x0, .y = inner.y1 } });
    try polygon(events, allocator, index, edge, .{ .{ .x = inner.x1, .y = inner.y0 }, .{ .x = outer.x1, .y = inner.y0 }, .{ .x = outer.x1, .y = inner.y1 }, .{ .x = inner.x1, .y = inner.y1 } });
}

fn paintOutline(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, box: layout.Box, paint: intake.OutlinePaint, scroll: u32) !void {
    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    const x: i64 = @as(i64, box.rect.x) * 64;
    const y: i64 = @as(i64, v.y_64) - @as(i64, scroll) * 64;
    if (@mod(y, 64) != 0 or @mod(v.height_64, 64) != 0) return error.UnsupportedOutlinePaint;
    const rect: OutlineRect = .{ .x0 = x, .y0 = y, .x1 = x + @as(i64, box.rect.width) * 64, .y1 = y + v.height_64 };
    const offset = @as(i64, paint.offset) * 64;
    // Ink can cover the inset border box, but a very negative offset never
    // inverts its contour. Clamp independently along each physical axis.
    const ox = @max(offset, -@divFloor(rect.x1 - rect.x0, 2));
    const oy = @max(offset, -@divFloor(rect.y1 - rect.y0, 2));
    const at: OutlineRect = .{ .x0 = rect.x0 - ox, .x1 = rect.x1 + ox, .y0 = rect.y0 - oy, .y1 = rect.y1 + oy };
    if (@mod(ox, 64) != 0 or @mod(oy, 64) != 0) return error.UnsupportedOutlinePaint;
    const color = colorOf(paint.color);
    if (paint.stroke == .double and paint.width >= 3) {
        const band = (paint.width + 1) / 3;
        try outlineRing(events, allocator, index, at, .{ .width = band, .color = color });
        try outlineRing(events, allocator, index, at.out(@as(i64, paint.width - band) * 64), .{ .width = band, .color = color });
    } else {
        try outlineRing(events, allocator, index, at, .{ .width = paint.width, .color = color });
    }
}

fn bevelSide(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, side: usize, rect: OutlineRect, padding: OutlineRect, interface: OutlineRect, edge: PaintEdge) !void {
    const light: [4]f32 = .{ 238.0 / 255.0, 238.0 / 255.0, 238.0 / 255.0, 1 };
    const dark: [4]f32 = .{ 154.0 / 255.0, 154.0 / 255.0, 154.0 / 255.0, 1 };
    const near = side == 0 or side == 3;
    const two_tone = edge.style == .groove or edge.style == .ridge;
    const lit = near == (edge.style == .outset or edge.style == .ridge);
    const rim = if (lit or (two_tone and edge.width == 1)) light else dark;
    const core = if (lit) dark else light;
    const outside = rectangleSide(rect, side);
    const middle = rectangleSide(if (two_tone and edge.width > 1) interface else padding, side);
    try polygon(events, allocator, index, .{ .width = edge.width, .color = rim }, .{ outside[0], outside[1], middle[1], middle[0] });
    if (two_tone and edge.width > 1) {
        const inside = rectangleSide(padding, side);
        try polygon(events, allocator, index, .{ .width = edge.width, .color = core }, .{ middle[0], middle[1], inside[1], inside[0] });
    }
}

fn rectangleSide(rect: OutlineRect, side: usize) [2]PaintPoint {
    const corners = [4]PaintPoint{
        .{ .x = rect.x0, .y = rect.y0 }, .{ .x = rect.x1, .y = rect.y0 },
        .{ .x = rect.x1, .y = rect.y1 }, .{ .x = rect.x0, .y = rect.y1 },
    };
    return .{ corners[side], corners[(side + 1) % 4] };
}

fn certifyDottedFrames(page: *const intake.Frame, boxes: []const intake.StyledBox, options: layout.Options) !void {
    for (boxes, 0..) |item, i| {
        const edges = item.border_edges orelse continue;
        const sides = [_]intake.BorderEdge{ edges.top, edges.right, edges.bottom, edges.left };
        var dotted = false;
        for (sides) |edge| dotted = dotted or (edge.width != 0 and edge.style == .dotted);
        if (!dotted) continue;
        const box = item.geometry;
        const visible = box.visible orelse return error.UnsupportedDottedBorderScope;
        if (options.scroll_y != 0 or page.backdrops.count != 0 or page.local_polygon != null or
            box.line_count != 0 or box.actionable or box.continuations != null or box.precise != null or
            box.visible_precise != null or box.horizontal != null or !std.meta.eql(box.rect, visible) or
            @as(u64, box.rect.x) + box.rect.width > options.width or @as(u64, box.rect.y) + box.rect.height > options.height or
            item.source_node == 0 or item.programmatic_viewport_fixed or item.rounded_svg_text_owner != null or
            item.control or item.intrinsic_overlay or item.hidden_box_paint or item.native_plate != null or
            item.control_group != null or item.opacity != 1 or item.outline != null or item.inset_shadow != null or
            item.exterior_shadow != null or item.border_image != null or item.background_clip != .border_box or
            item.orthogonal_overlay != null or item.inline_bands != null or item.column_rule != null or item.gap_rules != null or
            !cascade.PaintRadius.squareAll(item.radii) or page.svg_graphics[i] != null or page.background_svgs[i] != null)
            return error.UnsupportedDottedBorderScope;
        try checkDottedEdges(.{ .x0 = @as(i64, box.rect.x) * 64, .y0 = @as(i64, box.rect.y) * 64, .x1 = (@as(i64, box.rect.x) + box.rect.width) * 64, .y1 = (@as(i64, box.rect.y) + box.rect.height) * 64 }, .{ paintEdge(sides[0]), paintEdge(sides[1]), paintEdge(sides[2]), paintEdge(sides[3]) });
    }
}

fn checkDottedEdges(box: OutlineRect, edges: [4]PaintEdge) !void {
    const w = box.x1 - box.x0;
    const h = box.y1 - box.y0;
    if (@mod(box.x0, 64) != 0 or @mod(box.y0, 64) != 0 or @mod(w, 64) != 0 or @mod(h, 64) != 0 or
        w < 14 * 64 or w > 41 * 64 or h < 14 * 64 or h > 41 * 64)
        return error.UnsupportedDottedBorderScope;
    const thickness = edges[0].width;
    if (thickness < 1 or thickness > 3) return error.UnsupportedDottedBorderScope;
    for (edges) |edge| {
        if (edge.width != thickness or edge.style != .dotted or edge.color[3] != 1 or !std.meta.eql(edge.color, edges[0].color))
            return error.UnsupportedDottedBorderScope;
    }
}

fn dotAt(position: usize, outer_length: usize) bool {
    return position == 0 or position % 2 != outer_length % 2;
}

fn paintDottedFrame(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, box: OutlineRect, edges: [4]PaintEdge) !void {
    try checkDottedEdges(box, edges);
    const w: usize = @intCast(@divExact(box.x1 - box.x0, 64));
    const h: usize = @intCast(@divExact(box.y1 - box.y0, 64));
    const color = edges[0].color;
    if (edges[0].width != 1) {
        const prepared = dotted_fit.prepare(w, h, edges[0].width, max_paint_events -| events.items.len) catch |err| return switch (err) {
            error.GeometryScope => error.UnsupportedDottedBorderScope,
            error.PaintLimit => error.PaintLimit,
        };
        // Allocate the entire batch before enqueueing any part of this
        // border. Later general paint still shares the same event ceiling.
        try events.ensureUnusedCapacity(allocator, prepared.event_count);
        var bands = prepared.bands;
        while (bands.next()) |part| {
            try addEvent(events, allocator, index, .{ .pattern_rect = .{
                .x = box.x0 + @as(i64, @intCast(part.x)) * 64,
                .y = box.y0 + @as(i64, @intCast(part.y)) * 64,
                .w = @as(i64, @intCast(part.width)) * 64,
                .h = @as(i64, @intCast(part.height)) * 64,
                .color = color,
                .dotted = true,
            } });
        }
        return;
    }
    for (0..w) |x| if (dotAt(x, w)) {
        const draw = box.x0 + @as(i64, @intCast(x)) * 64;
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = draw, .y = box.y0, .w = 64, .h = 64, .color = color, .dotted = true } });
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = draw, .y = box.y1 - 64, .w = 64, .h = 64, .color = color, .dotted = true } });
    };
    // Horizontal strips own every corner. Never emit that coverage twice.
    for (1..h - 1) |y| if (dotAt(y, h)) {
        const draw = box.y0 + @as(i64, @intCast(y)) * 64;
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = box.x0, .y = draw, .w = 64, .h = 64, .color = color, .dotted = true } });
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = box.x1 - 64, .y = draw, .w = 64, .h = 64, .color = color, .dotted = true } });
    };
}

fn paintDashedFrame(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, box: OutlineRect, edges: [4]PaintEdge) !void {
    const unit: i64 = 64;
    const wide = box.x1 - box.x0;
    const high = box.y1 - box.y0;
    if (@mod(box.x0, unit) != 0 or @mod(box.y0, unit) != 0 or @mod(wide, unit) != 0 or @mod(high, unit) != 0 or
        wide < 2 * unit or high < 2 * unit) return error.UnsupportedDashedBorderScope;
    for (edges) |e| {
        if (e.style != .dashed or e.width != 1 or !std.meta.eql(e.color, edges[0].color))
            return error.UnsupportedDashedBorderScope;
    }
    const color = edges[0].color;
    if (color[3] == 0) return;
    var horizontal = dashed_border.Side.init(@intCast(@divExact(wide, unit))) orelse return error.UnsupportedDashedBorderScope;
    var vertical = dashed_border.Side.init(@intCast(@divExact(high, unit))) orelse return error.UnsupportedDashedBorderScope;
    while (horizontal.next()) |dash| {
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = box.x0 + dash.first_64, .y = box.y0, .w = dash.end_64 - dash.first_64, .h = unit, .color = color } });
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = box.x0 + dash.first_64, .y = box.y1 - unit, .w = dash.end_64 - dash.first_64, .h = unit, .color = color } });
    }
    while (vertical.next()) |dash| {
        // Horizontal sides own corner coverage. Do not blend a
        // partly-transparent corner twice.
        const lo = @max(unit, dash.first_64);
        const hi = @min(high - unit, dash.end_64);
        if (hi <= lo) continue;
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = box.x0, .y = box.y0 + lo, .w = unit, .h = hi - lo, .color = color } });
        try addEvent(events, allocator, index, .{ .pattern_rect = .{ .x = box.x1 - unit, .y = box.y0 + lo, .w = unit, .h = hi - lo, .color = color } });
    }
}

fn hasAlphaBorder(edges: [4]PaintEdge) bool {
    for (edges) |e| if (e.width > 0 and e.color[3] > 0 and e.color[3] < 1) return true;
    return false;
}

fn paintSolidAlphaBands(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, outer: OutlineRect, inner: OutlineRect, edges: [4]PaintEdge, backdrop: ?cascade.Color) !void {
    if (@mod(outer.y0, 64) != 0 or @mod(outer.y1, 64) != 0) return error.UnsupportedAlphaBorderScope;
    for (edges, 0..) |edge, side| {
        if (edge.width == 0) continue;
        if (edge.style != .solid) return error.UnsupportedAlphaBorderScope;
        const next = edges[(side + 1) % 4];
        if (next.width != 0 and !std.meta.eql(edge.color, next.color)) return error.UnsupportedAlphaBorderJoin;
    }
    // Disjoint integral bands; same inks never lay twice at a corner.
    const regions = [4]OutlineRect{
        .{ .x0 = outer.x0, .x1 = outer.x1, .y0 = outer.y0, .y1 = inner.y0 },
        .{ .x0 = inner.x1, .x1 = outer.x1, .y0 = inner.y0, .y1 = inner.y1 },
        .{ .x0 = outer.x0, .x1 = outer.x1, .y0 = inner.y1, .y1 = outer.y1 },
        .{ .x0 = outer.x0, .x1 = inner.x0, .y0 = inner.y0, .y1 = inner.y1 },
    };
    const one_ring = for (edges) |edge| {
        if (edge.width == 0 or !std.meta.eql(edge.color, edges[0].color)) break false;
    } else true;
    for (edges, regions) |e, q| {
        if (e.width == 0 or e.color[3] == 0 or q.x0 >= q.x1 or q.y0 >= q.y1) continue;
        var ink_edge = e;
        const black_ink = e.color[0] == 0 and e.color[1] == 0 and e.color[2] == 0;
        const white_ink = e.color[0] == 1 and e.color[1] == 1 and e.color[2] == 1;
        if (e.color[3] != 1 and backdrop != null and (one_ring or black_ink or white_ink)) {
            var u: [4]u8 = undefined;
            for (e.color, &u) |channel, *byte| byte.* = @intFromFloat(@round(channel * 255));
            const sample: cascade.Color = .{ .r = u[0], .g = u[1], .b = u[2], .a = u[3] };
            ink_edge.color = colorOf(compositeStockOpaqueShadow(sample, backdrop).?);
        }
        try polygon(events, allocator, index, ink_edge, .{ .{ .x = q.x0, .y = q.y0 }, .{ .x = q.x1, .y = q.y0 }, .{ .x = q.x1, .y = q.y1 }, .{ .x = q.x0, .y = q.y1 } });
    }
}

fn paintIndependentEdges(events: *std.ArrayList(PaintEvent), allocator: std.mem.Allocator, index: usize, box: layout.Rect, precise: ?layout.VerticalGeometry, scroll: u32, edges: [4]PaintEdge, backdrop: ?cascade.Color) !void {
    const y_64: i64 = if (precise) |v| v.y_64 else @as(i64, box.y) * 64;
    const height_64: i64 = if (precise) |v| v.height_64 else @as(i64, box.height) * 64;
    if (@as(u64, edges[3].width) + edges[1].width > box.width or
        (@as(i64, edges[0].width) + edges[2].width) * 64 > height_64)
        return error.InconsistentBorder;
    const x0: i64 = @as(i64, box.x) * 64;
    const y0: i64 = y_64 - @as(i64, scroll) * 64;
    const x1: i64 = x0 + @as(i64, box.width) * 64;
    const y1: i64 = y0 + height_64;
    const l = x0 + @as(i64, edges[3].width) * 64;
    const r = x1 - @as(i64, edges[1].width) * 64;
    const t = y0 + @as(i64, edges[0].width) * 64;
    const b = y1 - @as(i64, edges[2].width) * 64;
    for (edges) |edge| if (edge.width > 0 and edge.style == .dotted)
        return paintDottedFrame(events, allocator, index, .{ .x0 = x0, .x1 = x1, .y0 = y0, .y1 = y1 }, edges);
    for (edges) |edge| {
        if (edge.width > 0 and edge.style == .dashed)
            return paintDashedFrame(events, allocator, index, .{ .x0 = x0, .x1 = x1, .y0 = y0, .y1 = y1 }, edges);
    }
    if (hasAlphaBorder(edges))
        return paintSolidAlphaBands(events, allocator, index, .{ .x0 = x0, .x1 = x1, .y0 = y0, .y1 = y1 }, .{ .x0 = l, .x1 = r, .y0 = t, .y1 = b }, edges, backdrop);
    var active: usize = 0;
    var doubled: usize = 0;
    var uniform = true;
    const unit: i64 = 64;
    for (edges) |edge| {
        if (edge.width == 0) continue;
        active += 1;
        if (edge.style == .double and edge.width >= 3) doubled += 1;
        uniform = uniform and edge.width == edges[0].width and std.meta.eql(edge.color, edges[0].color);
    }
    var beveled: usize = 0;
    for (edges) |edge| if (edge.width > 0) switch (edge.style) {
        .groove, .ridge, .inset, .outset => {
            if (!edge.current_color and edge.color[3] != 0) return error.UnsupportedBeveledBorderColor;
            beveled += 1;
        },
        else => {},
    };
    if (beveled != 0) {
        if (@mod(y0, unit) != 0 or @mod(y1, unit) != 0) return error.UnsupportedBeveledBorderGeometry;
        if (beveled != active) return error.UnsupportedBeveledBorderJoin;
        const rect: OutlineRect = .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 };
        const padding: OutlineRect = .{ .x0 = l, .y0 = t, .x1 = r, .y1 = b };
        const middle: OutlineRect = .{
            .x0 = x0 + @as(i64, (edges[3].width + 1) / 2) * unit,
            .y0 = y0 + @as(i64, (edges[0].width + 1) / 2) * unit,
            .x1 = x1 - @as(i64, edges[1].width / 2) * unit,
            .y1 = y1 - @as(i64, edges[2].width / 2) * unit,
        };
        if (active != 1 and !(active == 4 and uniform and edges[0].style == edges[1].style and edges[0].style == edges[2].style and edges[0].style == edges[3].style)) return error.UnsupportedBeveledBorderJoin;
        for (edges, 0..) |edge, side| if (edge.width > 0 and (edge.current_color or edge.color[3] != 0))
            try bevelSide(events, allocator, index, side, rect, padding, middle, edge);
        return;
    }
    if (doubled != 0) {
        if (@mod(y0, unit) != 0 or @mod(y1, unit) != 0) return error.UnsupportedDoubleBorderGeometry;
        const rect: OutlineRect = .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 };
        if (doubled == 4 and uniform) {
            const band = (edges[0].width + 1) / 3;
            const stripe: PaintEdge = .{ .width = band, .color = edges[0].color };
            try outlineRing(events, allocator, index, rect.out(-@as(i64, band) * unit), stripe);
            try outlineRing(events, allocator, index, rect.out(-@as(i64, edges[0].width) * unit), stripe);
            return;
        }
        if (active != 1) return error.UnsupportedDoubleBorderJoin;
        for (edges, 0..) |edge, side| {
            if (edge.width == 0) continue;
            const full = @as(i64, edge.width) * unit;
            const band_width = (edge.width + 1) / 3;
            const band = @as(i64, band_width) * unit;
            const stripe: PaintEdge = .{ .width = band_width, .color = edge.color };
            for ([2]i64{ 0, full - band }) |gap| {
                const piece: OutlineRect = switch (side) {
                    0 => .{ .x0 = x0, .y0 = y0 + gap, .x1 = x1, .y1 = y0 + gap + band },
                    1 => .{ .x0 = x1 - gap - band, .y0 = y0, .x1 = x1 - gap, .y1 = y1 },
                    2 => .{ .x0 = x0, .y0 = y1 - gap - band, .x1 = x1, .y1 = y1 - gap },
                    3 => .{ .x0 = x0 + gap, .y0 = y0, .x1 = x0 + gap + band, .y1 = y1 },
                    else => unreachable,
                };
                try polygon(events, allocator, index, stripe, .{
                    .{ .x = piece.x0, .y = piece.y0 }, .{ .x = piece.x1, .y = piece.y0 },
                    .{ .x = piece.x1, .y = piece.y1 }, .{ .x = piece.x0, .y = piece.y1 },
                });
            }
        }
        return;
    }
    // Same-color solid integral borders have no visible miter boundary.
    // Use four disjoint orthogonal bands so independent SVG antialiasing
    // cannot expose background color between diagonal side polygons.
    if (@mod(y0, 64) == 0 and @mod(y1, 64) == 0 and edges[0].color[3] == 1 and
        std.meta.eql(edges[0].color, edges[1].color) and std.meta.eql(edges[0].color, edges[2].color) and
        std.meta.eql(edges[0].color, edges[3].color))
    {
        try polygon(events, allocator, index, edges[0], .{
            .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = t }, .{ .x = x0, .y = t },
        });
        try polygon(events, allocator, index, edges[1], .{
            .{ .x = r, .y = t }, .{ .x = x1, .y = t }, .{ .x = x1, .y = b }, .{ .x = r, .y = b },
        });
        try polygon(events, allocator, index, edges[2], .{
            .{ .x = x0, .y = b }, .{ .x = x1, .y = b }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 },
        });
        try polygon(events, allocator, index, edges[3], .{
            .{ .x = x0, .y = t }, .{ .x = l, .y = t }, .{ .x = l, .y = b }, .{ .x = x0, .y = b },
        });
        return;
    }
    // Draw each side as one closed color patch. Adjacent sides meet along
    // the line between their outer corner and inner padding-box corner.
    try polygon(events, allocator, index, edges[0], .{
        .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = r, .y = t }, .{ .x = l, .y = t },
    });
    try polygon(events, allocator, index, edges[1], .{
        .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = r, .y = b }, .{ .x = r, .y = t },
    });
    try polygon(events, allocator, index, edges[2], .{
        .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 }, .{ .x = l, .y = b }, .{ .x = r, .y = b },
    });
    try polygon(events, allocator, index, edges[3], .{
        .{ .x = x0, .y = y1 }, .{ .x = x0, .y = y0 }, .{ .x = l, .y = t }, .{ .x = l, .y = b },
    });
}

fn writePoint64(w: *std.Io.Writer, value: i64) !void {
    if (@mod(value, 64) == 0) return w.print("{d}", .{@divExact(value, 64)});
    return w.print("{d:.6}", .{@as(f64, @floatFromInt(value)) / 64});
}

fn colorHex(rgba: [4]f32) [6]u8 {
    var bytes: [3]u8 = undefined;
    for (&bytes, rgba[0..3]) |*dst, channel| dst.* = @intFromFloat(@round(channel * 255));
    return std.fmt.bytesToHex(bytes, .lower);
}

fn writePoint(w: *std.Io.Writer, p: native_text.Point) !void {
    try w.print("{d} {d} ", .{ p.x, p.y });
}

fn legacyIndex(r: Instance) !usize {
    const table = burin.font_data;
    const cp = r.glyphCodepoint();
    if (cp < table.FIRST_CODEPOINT or cp > table.LAST_CODEPOINT) return error.UnsupportedTrustedPaint;
    return cp - table.FIRST_CODEPOINT;
}

/// Same normalized outlines as Burin's bundled legacy SVG face, used only
/// when older fixed-grid labels coexist with newly decorated blocks.
fn emitLegacyGlyphDef(w: *std.Io.Writer, index: usize) !void {
    const table = burin.font_data;
    const rec = table.GLYPHS[index];
    if (rec.curve_len == 0) return;
    const span = float(table.ASCENDER - table.DESCENDER);
    const origin_x = @min(0, float(rec.x_min));
    const asc = float(table.ASCENDER);
    try w.print("<path id=\"grid{d}\" d=\"", .{index});
    var previous: ?[2]i16 = null;
    for (table.CURVES[rec.curve_start..][0..rec.curve_len]) |c| {
        if (previous == null or previous.?[0] != c.x0 or previous.?[1] != c.y0) {
            if (previous != null) try w.writeByte('Z');
            try w.print("M{d:.3} {d:.3}", .{ (float(c.x0) - origin_x) / span, (asc - float(c.y0)) / span });
        }
        try w.print("Q{d:.3} {d:.3} {d:.3} {d:.3}", .{
            (float(c.cx) - origin_x) / span, (asc - float(c.cy)) / span,
            (float(c.x1) - origin_x) / span, (asc - float(c.y1)) / span,
        });
        previous = .{ c.x1, c.y1 };
    }
    try w.writeAll("Z\"/>\n");
}

/// The trusted text profile consumes the same ordered rectangle queue as
/// legacy paint, interleaving real glyph paths at their original draw
/// boundaries. This backend accepts only the flat box primitives the scope
/// currently builds, so unavailable gradients/filters cannot be dropped.
fn writeGlyphOutline(w: *std.Io.Writer, segments: []const native_text.Segment) !void {
    for (segments) |segment| switch (segment) {
        .move => |p| {
            try w.writeAll("M");
            try writePoint(w, p);
        },
        .line => |p| {
            try w.writeAll("L");
            try writePoint(w, p);
        },
        .quad => |p| {
            try w.writeAll("Q");
            try writePoint(w, p.control);
            try writePoint(w, p.end);
        },
        .close => try w.writeAll("Z"),
    };
    try w.writeAll("\"/>\n");
}

fn outlinedKey(glyph: OutlinePlacement) u32 {
    return glyph.face_id * 65_536 + glyph.glyph_id.?;
}

fn snapOverlayEdge(value: u32) u32 {
    const unit = layout.subpixels_per_px;
    return ((value + unit / 2) / unit) * unit;
}

fn writeRoundedSvgOwnerOpen(w: *std.Io.Writer, svg: SvgPaint, event_id: usize, owner: u16) !void {
    if (svg.graphic.cover or svg.scroll_y != 0 or owner >= svg.page.result.boxes_written)
        return error.UnsupportedRoundedSvgOwner;
    const host = svg.page.boxes[owner];
    const rect = host.geometry.rect;
    if (host.hidden_box_paint or host.geometry.actionable or rect.width == 0 or rect.height == 0)
        return error.UnsupportedRoundedSvgOwner;
    const wpx: f64 = @floatFromInt(rect.width);
    const hpx: f64 = @floatFromInt(rect.height);
    const radii = try cascade.PaintRadius.resolve(host.radii, wpx, hpx);
    // One circular uniform radius retains the authored rect semantics of
    // the CSS overflow shape. Unequal/elliptical radii are not projected.
    for (radii) |r| if (r.x != radii[0].x or r.y != radii[0].x)
        return error.UnsupportedRoundedSvgOwner;
    if (radii[0].x == 0) return error.UnsupportedRoundedSvgOwner;
    try w.print("<clipPath id=\"svg-owner-{d}\" clipPathUnits=\"userSpaceOnUse\"><rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" rx=\"{d}\">" ++
        "</rect></clipPath><g clip-path=\"url(#svg-owner-{d})\"", .{ event_id, rect.x, rect.y, rect.width, rect.height, radii[0].x, event_id });
    if (svg.graphic.clipped_label_index) |slot| {
        const label = svg.page.clipped_svg_labels[slot];
        try w.print(" data-css-clipped-label=\"{d}\" data-css-clipped-label-layout-px64=\"{d} {d} 64 64\"", .{ label.source_node, label.x_64, label.y_64 });
    }
    try w.writeAll(">\n");
}

// Rebind an ordinary device clip to the same Frame and exact source slot at
// paint time. A geometric rectangle alone conveys no clipping authority.
fn positionedSvgOwner(svg: SvgPaint, options: layout.Options) !OwnedPositionedSvgClip {
    const p = svg.positioned_clip orelse return error.UnprovedPositionedSvgClip;
    if (p.slot >= svg.page.result.boxes_written or svg.scroll_y != 0 or svg.horizontal != null or svg.inline_strut)
        return error.UnprovedPositionedSvgClip;
    const item = svg.page.boxes[p.slot];
    const phase = svg.page.usedPositionedSvg(p.slot) orelse return error.UnprovedPositionedSvgClip;
    if (item.source_node != p.source.node or item.geometry.id != p.source.box_id or
        !std.meta.eql(item.geometry.rect, svg.rect) or !phase.default_svg_clip or phase.padding_y_64 == null or
        !std.meta.eql(svg.page.svg_graphics[p.slot].?, svg.graphic))
        return error.UnprovedPositionedSvgClip;
    const exact = phase.aperture64(0) orelse return error.UnprovedPositionedSvgClip;
    if (exact.y != svg.vertical.y_64 or exact.height != svg.vertical.height_64)
        return error.UnprovedPositionedSvgClip;
    const expected = svg_viewport_geometry.positionedRootClip(.{
        .x = exact.x,
        .y = exact.y,
        .width = exact.width,
        .height = exact.height,
        .parent_y64 = phase.padding_y_64.?,
        .view = .{ svg.graphic.view_box.x, svg.graphic.view_box.y, svg.graphic.view_box.width, svg.graphic.view_box.height },
        .viewport = .{ options.width, options.height },
    }) orelse return error.UnprovedPositionedSvgClip;
    if (!std.meta.eql(p.device, expected)) return error.UnprovedPositionedSvgClip;
    return p;
}

// A witness is pre-blend ink and its actual serialized hard clip/time only.
// It must not be used as resulting framebuffer color or effect authority.
const SvgInkLayers = struct {
    items: [8]SvgInkLayer = undefined,
    count: usize = 0,
    complete: bool = true,

    fn append(self: *SvgInkLayers, path: intake.SvgPath, ordinal: usize) void {
        if (!self.complete) return;
        if (self.count == self.items.len or path.stroke != null or path.vector_lab != null or
            path.oval_index != null or path.translation.active())
        {
            self.complete = false;
            return;
        }
        self.items[self.count] = .{ .ordinal = ordinal, .rgba = .{ path.fill.r, path.fill.g, path.fill.b, path.fill.a } };
        self.count += 1;
    }
};

const crisp_svg_rect = @import("owned_crisp_rect.zig");
fn writeNativeCrispSvgRect(w: *std.Io.Writer, svg: SvgPaint, path: intake.SvgPath, x64: i64, y64: i64, width64: i64, height64: i64) !bool {
    if (path.shape_hint.antialiased() or path.oval_index != null or path.stroke != null or path.vector_lab != null or path.translation.active() or
        svg.graphic.rounded_clip_owner != null or svg.graphic.cover or @mod(x64, 64) != 0 or @mod(y64, 64) != 0 or width64 <= 0 or height64 <= 0 or
        @mod(width64, 64) != 0 or @mod(height64, 64) != 0) return false;
    const v = svg.graphic.view_box;
    if (v.width != @as(f64, @floatFromInt(@divExact(width64, 64))) or
        v.height != @as(f64, @floatFromInt(@divExact(height64, 64))) or
        v.x != @floor(v.x) or v.y != @floor(v.y)) return false;
    const left: i32 = @intFromFloat(v.x);
    const top: i32 = @intFromFloat(v.y);
    const region: crisp_svg_rect.Box = .{
        .left = left,
        .top = top,
        .right = left + @as(i32, @intFromFloat(v.width)),
        .bottom = top + @as(i32, @intFromFloat(v.height)),
    };
    var decoded: [5]intake.SvgSymbols.PathSegment = undefined;
    const path_data = intake.SvgSymbols.decodePath(svg.page.svgPathData(path), &decoded) catch return false;
    const edges = crisp_svg_rect.closedRectangle(path_data) orelse return false;
    const bounds = crisp_svg_rect.snapped(edges, region) orelse return false;
    // The shape can be empty only from proved logical/device intersection.
    if (bounds.left == bounds.right or bounds.top == bounds.bottom) return true;
    const color = colorOf(path.fill);
    try w.print("<rect data-kind=\"native-crisp-svg-rect\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"#{s}\"", .{
        bounds.left, bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top, colorHex(color),
    });
    try writeFillAlpha(w, color[3]);
    try w.writeAll("/>\n");
    return true;
}

noinline fn writeContainedHostedSvg(w: *std.Io.Writer, svg: SvgPaint, natural: intake.HostedSvgObjectFit.Natural, event_id: usize) !void {
    if (svg.scroll_y != 0 or svg.inline_strut or svg.positioned_clip != null or svg.wide_stroke != null or
        svg.graphic.blockified_flex or svg.graphic.exact_block_viewport or svg.graphic.owned_inline_root_clip or svg.graphic.cover or
        svg.graphic.rounded_clip_owner != null or svg.graphic.rounded_followed_by_label != null or svg.graphic.clipped_label_index != null)
        return error.UnprovedHostedSvgObjectFit;
    const v = svg.graphic.view_box;
    const used = try intake.HostedSvgObjectFit.centeredContain(.{
        .x = if (svg.horizontal) |n| n.x_px64 else @as(i64, svg.rect.x) * 64,
        .y = svg.vertical.y_64,
        .w = if (svg.horizontal) |n| n.width_px64 else svg.rect.width * 64,
        .h = svg.vertical.height_64,
    }, natural);
    // The fitter proves a positive material subset of the measured host
    // content box. An SVG child viewport still supplies local source mapping;
    // it is not a portable clipping primitive for exported product output.
    // Explicitly clip the authored source tape in its parent's coordinate
    // space, without moving or cropping its viewBox/phase.
    try w.print("<defs><clipPath id=\"object-contain-{d}\" clipPathUnits=\"userSpaceOnUse\"><rect x=\"", .{event_id});
    try writePoint64(w, used.x);
    try w.writeAll("\" y=\"");
    try writePoint64(w, used.y);
    try w.writeAll("\" width=\"");
    try writePoint64(w, used.w);
    try w.writeAll("\" height=\"");
    try writePoint64(w, used.h);
    try w.print("\"/></clipPath></defs><g clip-path=\"url(#object-contain-{d})\">\n", .{event_id});
    try w.writeAll("<svg data-kind=\"svg-path-viewport\" data-object-fit=\"contain\" x=\"");
    try writePoint64(w, used.x);
    try w.writeAll("\" y=\"");
    try writePoint64(w, used.y);
    try w.writeAll("\" width=\"");
    try writePoint64(w, used.w);
    try w.writeAll("\" height=\"");
    try writePoint64(w, used.h);
    try w.print("\" viewBox=\"{d:.8} {d:.8} {d:.8} {d:.8}\" overflow=\"hidden\">\n", .{ v.x, v.y, v.width, v.height });
    try writeSourceSvgTape(w, svg.page, svg.graphic, false, null, null);
    try w.writeAll("</svg></g>\n");
}

fn writeSvgGraphic(w: *std.Io.Writer, svg: SvgPaint, event_id: usize, native_wide_gamut_first: bool, ink_layers: ?*SvgInkLayers) !void {
    if (svg.graphic.hosted_contain) |natural| {
        if (native_wide_gamut_first or ink_layers != null) return error.UnprovedHostedSvgObjectFit;
        return writeContainedHostedSvg(w, svg, natural, event_id);
    }
    const v = svg.graphic.view_box;
    const exact_viewport = if (svg.graphic.exact_block_viewport or svg.graphic.owned_inline_root_clip)
        try svg_viewport_geometry.exactBlockViewport(
            if (svg.horizontal) |h| .{ .x = h.x_px64, .y = svg.vertical.y_64, .width = h.width_px64, .height = svg.vertical.height_64 } else null,
            svg.graphic.cover,
            svg.inline_strut,
        )
    else
        null;
    const snap_viewport = svg.horizontal != null or svg.graphic.blockified_flex or svg.inline_strut;
    // Replaced inline roots snap their host paint origin and clip edges,
    // but do not resize the logical SVG viewport feeding default meet.
    const host_clip = if (svg.positioned_clip) |clip| clip.device else if (svg.graphic.owned_inline_root_clip) clip: {
        if (svg.graphic.exact_block_viewport or svg.graphic.rounded_clip_owner != null or svg.scroll_y != 0)
            return error.UnsupportedSvgViewport;
        break :clip try svg_viewport_geometry.inlineRootHostClip(exact_viewport.?);
    } else null;
    const py = if (host_clip) |r| r.y else if (exact_viewport) |r| r.y else if (snap_viewport) snapOverlayEdge(svg.vertical.y_64) else svg.vertical.y_64;
    const ph = if (exact_viewport) |r| r.height else if (snap_viewport) snapOverlayEdge(svg.vertical.y_64 + svg.vertical.height_64) - py else svg.vertical.height_64;
    const px = if (host_clip) |r| r.x else if (exact_viewport) |r| r.x else svg.rect.x * layout.subpixels_per_px;
    const pw = if (exact_viewport) |r| r.width else svg.rect.width * layout.subpixels_per_px;
    const single_round_clip = if (svg.graphic.rounded_followed_by_label == null) svg.graphic.rounded_clip_owner else null;
    if (single_round_clip) |owner| try writeRoundedSvgOwnerOpen(w, svg, event_id, owner);
    if (svg.graphic.cover) {
        try w.print("<clipPath id=\"object-cover-{d}\" clipPathUnits=\"userSpaceOnUse\"><rect x=\"", .{event_id});
        try writePoint64(w, svg.rect.x * layout.subpixels_per_px);
        try w.writeAll("\" y=\"");
        try writePoint64(w, @as(i64, py) - @as(i64, svg.scroll_y) * layout.subpixels_per_px);
        try w.writeAll("\" width=\"");
        try writePoint64(w, svg.rect.width * layout.subpixels_per_px);
        try w.writeAll("\" height=\"");
        try writePoint64(w, ph);
        try w.print("\"/></clipPath><g clip-path=\"url(#object-cover-{d})\">\n", .{event_id});
    }
    if (host_clip) |clip| {
        try w.print("<clipPath id=\"inline-root-host-{d}\" clipPathUnits=\"userSpaceOnUse\"><rect x=\"", .{event_id});
        try writePoint64(w, clip.x);
        try w.writeAll("\" y=\"");
        try writePoint64(w, clip.y);
        try w.writeAll("\" width=\"");
        try writePoint64(w, clip.width);
        try w.writeAll("\" height=\"");
        try writePoint64(w, clip.height);
        try w.print("\"/></clipPath><g clip-path=\"url(#inline-root-host-{d})\">\n", .{event_id});
    }
    try w.writeAll("<svg data-kind=\"svg-path-viewport\" x=\"");
    try writePoint64(w, px);
    try w.writeAll("\" y=\"");
    try writePoint64(w, @as(i64, py) - @as(i64, svg.scroll_y) * layout.subpixels_per_px);
    try w.writeAll("\" width=\"");
    try writePoint64(w, pw);
    try w.writeAll("\" height=\"");
    try writePoint64(w, ph);
    if (svg.horizontal) |exact| {
        try w.writeAll("\" data-layout-x=\"");
        try writePoint64(w, exact.x_px64);
        try w.writeAll("\" data-layout-y=\"");
        try writePoint64(w, @as(i64, svg.vertical.y_64) - @as(i64, svg.scroll_y) * layout.subpixels_per_px);
    } else if (svg.graphic.blockified_flex or svg.inline_strut) {
        try w.writeAll("\" data-layout-y=\"");
        try writePoint64(w, @as(i64, svg.vertical.y_64) - @as(i64, svg.scroll_y) * layout.subpixels_per_px);
    }
    if (svg.graphic.cover) try w.writeAll("\" preserveAspectRatio=\"xMidYMid slice");
    try w.print("\" viewBox=\"{d:.8} {d:.8} {d:.8} {d:.8}\" overflow=\"{s}\">\n", .{ v.x, v.y, v.width, v.height, if (host_clip != null) "visible" else "hidden" });
    try writeSourceSvgTape(w, svg.page, svg.graphic, native_wide_gamut_first, ink_layers, .{
        .svg = svg,
        .x = px,
        .y = @as(i64, py) - @as(i64, svg.scroll_y) * layout.subpixels_per_px,
        .w = pw,
        .h = ph,
    });
    try w.writeAll("</svg>\n");
    if (svg.graphic.cover or single_round_clip != null or host_clip != null) try w.writeAll("</g>\n");
}

const CrispSourceSvg = struct { svg: SvgPaint, x: i64, y: i64, w: i64, h: i64 };
fn writeSourceSvgTape(w: *std.Io.Writer, page: *const intake.Frame, graphic: intake.SvgGraphic, native_wide_gamut_first: bool, ink_layers: ?*SvgInkLayers, crisp: ?CrispSourceSvg) !void {
    for (page.svg_paths[graphic.start..][0..graphic.count], 0..) |path, path_index| {
        // The independent CSS profile never treats a serialized rendering
        // hint as proof of off-mode device coverage on another material.
        if (page.requires_native_svg_coverage and !path.shape_hint.antialiased() and path.vector_lab != null)
            return error.UnsupportedUsedSvgShapeRendering;
        if (path.vector_lab != null) {
            if (!native_wide_gamut_first or path_index != 0) return error.UnsupportedSvgFill;
            if (ink_layers) |layers| layers.complete = false;
            continue;
        }
        if (path.fill.a == 0 and path.stroke == null) continue;
        if (ink_layers == null) if (crisp) |p| {
            if (try writeNativeCrispSvgRect(w, p.svg, path, p.x, p.y, p.w, p.h)) continue;
        };
        if (page.requires_native_svg_coverage and !path.shape_hint.antialiased())
            return error.UnsupportedUsedSvgShapeRendering;
        if (path.oval_index) |slot| {
            const oval = page.svg_ovals[slot];
            switch (oval.kind) {
                .circle => try w.print("<circle cx=\"{d}\" cy=\"{d}\" r=\"{d}\"", .{ oval.cx, oval.cy, oval.rx }),
                .ellipse => try w.print("<ellipse cx=\"{d}\" cy=\"{d}\" rx=\"{d}\" ry=\"{d}\"", .{ oval.cx, oval.cy, oval.rx, oval.ry }),
            }
            if (oval.origin_rotation) |angle| try w.print(" transform=\"rotate({d})\"", .{angle});
        } else {
            try w.writeAll("<path");
            if (path.translation.active()) try w.print(" transform=\"translate({d} {d})\"", .{
                @as(f64, @floatFromInt(path.translation.x_half)) / 2,
                @as(f64, @floatFromInt(path.translation.y_half)) / 2,
            });
        }
        if (path.shape_hint != .auto) try w.print(" shape-rendering=\"{s}\"", .{path.shape_hint.svgValue()});
        if (path.fill.a == 0) {
            try w.writeAll(" fill=\"none\"");
        } else {
            const color = colorOf(path.fill);
            try w.print(" fill=\"#{s}\" fill-rule=\"{s}\"", .{ colorHex(color), @tagName(path.rule) });
            try writeFillAlpha(w, color[3]);
        }
        if (path.stroke) |stroke| {
            const stroke_color = colorOf(stroke.ink);
            try w.print(" stroke=\"#{s}\" stroke-width=\"{d:.8}\" stroke-linecap=\"{s}\" stroke-linejoin=\"{s}\"", .{
                colorHex(stroke_color), stroke.width, @tagName(stroke.cap), @tagName(stroke.join),
            });
            if (stroke.ink.a != 255) try w.print(" stroke-opacity=\"{d:.8}\"", .{stroke_color[3]});
        }
        if (path.oval_index == null) {
            try w.writeAll(" d=\"");
            // Strict SVG command, punctuation and numeric grammar has already
            // validated the owned token stream. No markup enters this branch.
            try w.writeAll(page.svgPathData(path));
            try w.writeAll("\"");
        }
        try w.writeAll("/>\n");
        if (ink_layers) |layers| layers.append(path, path_index);
    }
}

fn writeSignedScaleSvg(w: *std.Io.Writer, image: SignedScaleSvg) !void {
    const view = image.graphic.view_box;
    try cascade.ScalePaint.beginVector(w, image.rect, .{
        .left = view.x,
        .top = view.y,
        .width = view.width,
        .height = view.height,
    }, image.overflow);
    try writeSourceSvgTape(w, image.page, image.graphic, false, null, null);
    try w.writeAll("</svg>\n");
}

fn toRgb8(fill: [4]f32) [3]u8 {
    return .{ @intFromFloat(@round(fill[0] * 255)), @intFromFloat(@round(fill[1] * 255)), @intFromFloat(@round(fill[2] * 255)) };
}

fn backdropRect(r: Instance) backdrop_witness.Draw {
    if (r.kind != @backingInt(Kind.rect) or r.flags != 0 or r.border_width != 0)
        return .{ .unproved = null };
    const x, const y, const w, const h = r.rect;
    if (!(std.math.isFinite(x) and std.math.isFinite(y) and std.math.isFinite(w) and std.math.isFinite(h)) or
        @abs(x) > 32768 or @abs(y) > 32768 or w <= 0 or h <= 0 or w > 32768 or h > 32768)
        return .{ .unproved = null };
    const bounds: backdrop_witness.Rect = .{
        .left = @intFromFloat(@floor(x)),
        .top = @intFromFloat(@floor(y)),
        .right = @intFromFloat(@ceil(x + w)),
        .bottom = @intFromFloat(@ceil(y + h)),
    };
    if (@trunc(x) != x or @trunc(y) != y or @trunc(w) != w or @trunc(h) != h or r.fill_rgba[3] != 1)
        return .{ .unproved = bounds };
    return .{ .opaque_integer_rect = .{ .bounds = bounds, .ink = toRgb8(r.fill_rgba) } };
}

fn paintPrefix(out: []backdrop_witness.Draw, rects: []const Instance, events: []const PaintEvent) ![]const backdrop_witness.Draw {
    if (rects.len + events.len > out.len) return error.NativeTilePaintPrefixLimit;
    var n: usize = 0;
    var e: usize = 0;
    for (0..rects.len + 1) |i| {
        while (e < events.len and events[e].before_rect == i) : (e += 1) {
            // The material ordering is exact even when its paint extent is
            // unknown. In that case it cannot provide an opaque witness.
            out[n] = .{ .unproved = null };
            n += 1;
        }
        if (i == rects.len) break;
        out[n] = backdropRect(rects[i]);
        n += 1;
    }
    if (e != events.len) return error.InconsistentTrustedPaintOrder;
    return out[0..n];
}

// A device-aligned, opaque orthogonal SVG contour has only full or
// empty coverage. Convert the actual typed source once and emit only its
// exact covered pixels. No assumption about backdrop or neighboring paint.
fn writeIntegralGamutSvg(w: *std.Io.Writer, svg: SvgPaint, in_group: bool) !bool {
    if (in_group or !svg.graphic.exact_block_viewport or svg.graphic.rounded_clip_owner != null or svg.graphic.cover or svg.inline_strut or svg.scroll_y != 0 or svg.graphic.count != 1)
        return false;
    const h = svg.horizontal orelse return false;
    const path = svg.page.svg_paths[svg.graphic.start];
    const lab = path.vector_lab orelse return false;
    if (path.shape_hint != .auto or path.oval_index != null or path.stroke != null or path.translation.active() or h.x_px64 % 64 != 0 or svg.vertical.y_64 % 64 != 0 or
        h.width_px64 % 64 != 0 or svg.vertical.height_64 % 64 != 0)
        return false;
    const width = h.width_px64 / 64;
    const height = svg.vertical.height_64 / 64;
    const box = svg.graphic.view_box;
    if (width == 0 or height == 0 or width > 16 or height > 16 or box.x != 0 or box.y != 0 or
        box.width != @as(f64, @floatFromInt(width)) or box.height != @as(f64, @floatFromInt(height)))
        return false;
    var parsed: [64]intake.SvgSymbols.PathSegment = undefined;
    const path_commands = intake.SvgSymbols.decodePath(svg.page.svgPathData(path), &parsed) catch return false;
    var mask: [256]u16 = undefined;
    const coverage = intake.SvgPathCoverage.integralIdentityMask(path_commands, @intCast(width), @intCast(height), path.rule, &mask) catch return false;
    const rgb = lab.deviceSrgb();
    for (rgb) |c| if (!std.math.isFinite(c)) return error.UnsupportedSvgFill;
    const typed_ink: cascade.Color = .{
        .r = @intFromFloat(@round(std.math.clamp(rgb[0], 0, 1) * 255)),
        .g = @intFromFloat(@round(std.math.clamp(rgb[1], 0, 1) * 255)),
        .b = @intFromFloat(@round(std.math.clamp(rgb[2], 0, 1) * 255)),
    };
    for (0..height) |y| {
        const row = coverage[y * width ..][0..width];
        var x: usize = 0;
        while (x < width) {
            if (row[x] == 0) {
                x += 1;
                continue;
            }
            const start = x;
            while (x < width and row[x] != 0) x += 1;
            try w.print("<rect data-kind=\"native-integral-svg\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"1\" fill=\"#{s}\"/>\n", .{
                h.x_px64 / 64 + start, svg.vertical.y_64 / 64 + y, x - start, colorHex(colorOf(typed_ink)),
            });
        }
    }
    return true;
}

const native_prefix = @import("composite_ink_prefix.zig");
const native_glyph_mask = @import("native_glyph_mask.zig");
const grouped_dash = @import("grouped_dashed_ink.zig");

fn boundedInkRect(x: f64, y: f64, width: f64, height: f64) ?native_prefix.Box {
    if (!std.math.isFinite(x) or !std.math.isFinite(y) or !std.math.isFinite(width) or !std.math.isFinite(height) or
        width <= 0 or height <= 0 or x < -8190 or y < -8190 or x + width > 8190 or y + height > 8190)
        return null;
    return .{ .left = @intFromFloat(@floor(x)), .top = @intFromFloat(@floor(y)), .right = @intFromFloat(@ceil(x + width)), .bottom = @intFromFloat(@ceil(y + height)) };
}
fn intersectsInk(first: native_prefix.Box, second: native_prefix.Box) bool {
    return first.left < second.right and second.left < first.right and first.top < second.bottom and second.top < first.bottom;
}
fn deviceOffset(value: anytype) f64 {
    return @as(f64, @floatFromInt(value)) / 64;
}

fn writeOwnedRgb8(w: *std.Io.Writer, a: std.mem.Allocator, paint: intake.OwnedRgb8Background, source: []const u8) !void {
    const owner = paint.rect;
    const placement = paint.placement;
    const r = placement.draw;
    if (r.width == 0 or r.height == 0 or r.width > 128 or r.height > 128 or
        r.width * r.height > 4096 or r.x > 32768 or r.y > 32768 or
        !std.meta.eql(r, placement.visible(owner) orelse return error.UnprovedOwnedRgb8Background))
        return error.UnprovedOwnedRgb8Background;
    const image = try cascade.StaticBackground.IndexedPng.decodeRgb8(source, a);
    defer image.free(a);
    if (image.width != placement.dimensions.width or image.height != placement.dimensions.height)
        return error.UnprovedOwnedRgb8Background;
    const pixels = try a.alloc([3]u8, r.width * r.height);
    defer a.free(pixels);
    switch (placement.sampling() orelse return error.UnprovedOwnedRgb8Background) {
        .identity => {
            const sx: usize = @intCast(@as(i64, r.x) - placement.tile_x);
            const sy: usize = @intCast(@as(i64, r.y) - placement.tile_y);
            if (sx + r.width > image.width or sy + r.height > image.height) return error.UnprovedOwnedRgb8Background;
            for (0..r.height) |y| {
                const at = (sy + y) * image.width + sx;
                for (0..r.width) |x| {
                    const pixel = image.pixels[at + x];
                    if (pixel[3] != 255) return error.UnprovedOwnedRgb8Background;
                    pixels[y * r.width + x] = pixel[0..3].*;
                }
            }
        },
        .half_bilinear => {
            const q4 = cascade.StaticBackground.BackgroundQ4;
            const tile: q4.DeviceTile = .{ .x = placement.tile_x, .y = placement.tile_y, .width = placement.width, .height = placement.height };
            for (0..r.height) |y| {
                const span: q4.Span = .{ .image = image, .tile = tile, .first_x = tile.x, .row_y = @intCast(r.y + y) };
                for (0..r.width) |x| pixels[y * r.width + x] = try span.sampleInterior(@intCast(r.x + x));
            }
        },
    }
    const png = try conic_png.encodeOpaqueTile(a, pixels, r.width, r.height);
    defer a.free(png);
    const encoder = std.base64.standard.Encoder;
    const encoded = try a.alloc(u8, encoder.calcSize(png.len));
    defer a.free(encoded);
    _ = encoder.encode(encoded, png);
    try w.print("<image data-kind=\"owned-rgb8-background\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,{s}\"/>\n", .{ r.x, r.y, r.width, r.height, encoded });
}

fn writeOrderedPlate(w: *std.Io.Writer, allocator: std.mem.Allocator, opaque_canvas: [4]f32, plate: OrderedPlate, rects: []const Instance, draws: []const PaintEvent, fonts: *const TrustedFonts, active_group: bool) !void {
    if (active_group or opaque_canvas[3] != 1 or rects.len + draws.len > 510) return error.UnprovedNativePlate;
    const box = plate.bounds;
    const width: u32 = @intCast(box.right - box.left);
    const height: u32 = @intCast(box.bottom - box.top);
    if (width > 128 or height > 128 or width * height > 4096) return error.UnprovedNativePlate;
    const count: usize = width * height;
    var orders: [512]native_prefix.Draw = undefined;
    var used: usize = 0;
    var e: usize = 0;
    var masks: [12][]u16 = undefined;
    var owned: usize = 0;
    defer for (masks[0..owned]) |m| allocator.free(m);
    const shape = try allocator.alloc(native_text.Segment, 4096);
    defer allocator.free(shape);
    const commands = try allocator.alloc(intake.SvgSymbols.PathSegment, native_glyph_mask.limit);
    defer allocator.free(commands);
    var in_group = false;
    for (0..rects.len + 1) |i| {
        while (e < draws.len and draws[e].before_rect == i) : (e += 1) {
            switch (draws[e].material) {
                .open_group => {
                    if (in_group) return error.UnprovedNativePlate;
                    in_group = true;
                },
                .close_group => {
                    if (!in_group) return error.UnprovedNativePlate;
                    in_group = false;
                },
                .glyph => |g| {
                    if (g.color[3] != 1) return error.UnprovedNativePlate;
                    const face = fonts.faceAt(g.face_id) orelse return error.UnprovedNativePlate;
                    const glyph_id = g.glyph_id orelse try face.glyph(g.byte);
                    const segments = try face.outlines.glyphSegments(glyph_id, shape);
                    if (segments.len == 0) continue;
                    const points = try native_glyph_mask.plateCommands(segments, commands);
                    const hull = try intake.SvgPathCoverage.visualHull(points);
                    const scale = g.font_px / (@as(f64, @floatFromInt(face.metrics.units_per_em)) * 2);
                    const ox = deviceOffset(g.x_64) + @as(f64, @floatFromInt(g.x_sub64)) / 65536;
                    const oy = deviceOffset(g.y_64);
                    const bounds = boundedInkRect(ox + hull.left * scale - 1, oy + hull.top * scale - 1, (hull.right - hull.left) * scale + 2, (hull.bottom - hull.top) * scale + 2) orelse return error.UnprovedNativePlate;
                    if (!intersectsInk(box, bounds)) continue;
                    if (in_group or owned == masks.len) return error.UnprovedNativePlate;
                    masks[owned] = try allocator.alloc(u16, count);
                    const mask = masks[owned];
                    owned += 1;
                    try native_glyph_mask.samplePlate(points, .{ .x_64 = g.x_64, .x_sub64 = g.x_sub64, .y_64 = g.y_64, .px = g.font_px, .units_per_em = face.metrics.units_per_em }, box.left, box.top, width, height, mask);
                    orders[used] = .{ .stroke_mask = .{ .rect = box, .rgb = toRgb8(g.color), .mask = mask } };
                    used += 1;
                },
                .svg => |p| {
                    // The nested generated SVG viewport actually clips its
                    // fill and stroke. Cover has a separate clip; reject it.
                    if (p.graphic.cover) return error.UnprovedNativePlate;
                    const x = if (p.horizontal) |h| deviceOffset(h.x_px64) else @as(f64, @floatFromInt(p.rect.x));
                    const width_px = if (p.horizontal) |h| deviceOffset(h.width_px64) else @as(f64, @floatFromInt(p.rect.width));
                    const y = deviceOffset(p.vertical.y_64) - @as(f64, @floatFromInt(p.scroll_y));
                    const rect = boundedInkRect(x - 1, y - 1, width_px + 2, deviceOffset(p.vertical.height_64) + 2) orelse return error.UnprovedNativePlate;
                    if (intersectsInk(box, rect)) return error.UnprovedNativePlate;
                },
                .pattern_rect => |p| {
                    if (p.dotted) return error.UnprovedNativePlate;
                    const rect = boundedInkRect(deviceOffset(p.x) - 1, deviceOffset(p.y) - 1, deviceOffset(p.w) + 2, deviceOffset(p.h) + 2) orelse return error.UnprovedNativePlate;
                    if (intersectsInk(box, rect)) return error.UnprovedNativePlate;
                },
                .rounded => |p| {
                    const c = p.outer;
                    const rect = boundedInkRect(c.x - 1, c.y - 1, c.w + 2, c.h + 2) orelse return error.UnprovedNativePlate;
                    if (intersectsInk(box, rect)) return error.UnprovedNativePlate;
                },
                .ordered_plate => |p| if (intersectsInk(box, p.bounds)) return error.UnprovedNativePlate,
                // A standalone tiled gradient is not an authenticated ordered plate prefix.
                .diagonal_linear, .repeat_diagonal, .local_polygon, .peel10, .svg_rect2, .integral_svg_mask => return error.UnprovedNativePlate,
                else => return error.UnprovedNativePlate,
            }
        }
        if (i == rects.len) break;
        const rect = backdropRect(rects[i]);
        switch (rect) {
            .opaque_integer_rect => |p| {
                if (in_group and intersectsInk(box, p.bounds)) return error.UnprovedNativePlate;
                orders[used] = .{ .opaque_rect = .{ .rect = p.bounds, .rgb = p.ink } };
            },
            .unproved => |p| orders[used] = .{ .unproved = p },
        }
        used += 1;
    }
    if (e != draws.len or in_group) return error.UnprovedNativePlate;
    orders[used] = .{ .translucent_rect = .{ .rect = box, .ink = plate.ink.background } };
    var border_mask: [4096]u8 = undefined;
    try grouped_dash.rasterMask(width, height, border_mask[0..count]);
    orders[used + 1] = .{ .dashed_layer = .{ .rect = box, .ink = try grouped_dash.Drawing.fromColor(plate.ink.border), .mask = border_mask[0..count] } };
    var rgb: [4096][3]u8 = undefined;
    try native_prefix.replay(box, toRgb8(opaque_canvas), orders[0 .. used + 2], rgb[0..count]);
    const png = try conic_png.encodeOpaqueTile(allocator, rgb[0..count], width, height);
    defer allocator.free(png);
    const encoder = std.base64.standard.Encoder;
    const encoded = try allocator.alloc(u8, encoder.calcSize(png.len));
    defer allocator.free(encoded);
    _ = encoder.encode(encoded, png);
    try w.print("<image data-kind=\"native-wide-gamut-raster\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,", .{
        box.left, box.top, width, height,
    });
    try w.writeAll(encoded);
    try w.writeAll("\"/>\n");
}

fn writeWideGamutSvgFirst(w: *std.Io.Writer, allocator: std.mem.Allocator, options: layout.Options, canvas: [4]f32, svg: SvgPaint, rects: []const Instance, events: []const PaintEvent, isolated: bool) !bool {
    const paths = svg.page.svg_paths[svg.graphic.start..][0..svg.graphic.count];
    var has_lab = false;
    for (paths) |path| {
        if (path.vector_lab != null) has_lab = true;
    }
    if (!has_lab) return false;
    for (paths) |path| if (path.translation.active() or path.shape_hint != .auto) return error.UnsupportedSvgFill;
    if (isolated or !svg.graphic.exact_block_viewport or svg.graphic.rounded_clip_owner != null or svg.graphic.cover or svg.inline_strut or svg.scroll_y != 0)
        return error.UnsupportedSvgFill;
    const x = svg.horizontal orelse return error.UnsupportedSvgViewport;
    const lab = paths[0].vector_lab orelse return error.UnsupportedSvgFill;
    if (paths[0].stroke != null) return error.UnsupportedSvgFill;
    const max = intake.SvgSymbols.max_path_segments;
    const storage = try allocator.alloc(intake.SvgSymbols.PathSegment, max * 2);
    defer allocator.free(storage);
    const first = try intake.SvgSymbols.decodePath(svg.page.svgPathData(paths[0]), storage[0..max]);
    var hulls: [intake.SvgSymbols.max_paths - 1]intake.SvgPathCoverage.Hull = undefined;
    var used: usize = 0;
    for (paths[1..]) |path| {
        if (path.oval_index != null or path.vector_lab != null or path.stroke != null) return error.UnsupportedSvgFill;
        if (path.fill.a == 0) continue;
        const typed = try intake.SvgSymbols.decodePath(svg.page.svgPathData(path), storage[max..]);
        hulls[used] = try intake.SvgPathCoverage.visualHull(typed);
        used += 1;
    }
    var ordered: [512]backdrop_witness.Draw = undefined;
    const result = try wide_gamut_tile.build(allocator, .{
        .viewport = .{
            .x = @as(f64, @floatFromInt(x.x_px64)) / 64,
            .y = @as(f64, @floatFromInt(svg.vertical.y_64)) / 64,
            .width = @as(f64, @floatFromInt(x.width_px64)) / 64,
            .height = @as(f64, @floatFromInt(svg.vertical.height_64)) / 64,
        },
        .viewbox = svg.graphic.view_box,
        .first = first,
        .fill_rule = paths[0].rule,
        .remaining_ink = hulls[0..used],
        .source_srgb = lab.deviceSrgb(),
    }, .{
        .view_width = options.width,
        .view_height = options.height,
        .initial_canvas = if (canvas[3] == 1) toRgb8(canvas) else null,
        .prior = try paintPrefix(&ordered, rects, events),
        // Exact measured block SVG is intake's untransformed, unfiltered
        // scope. The branch above also requires root order, no opacity group
        // and no scrolling/cover projection. The writer's viewport clips all.
        .exact_order_clip_and_root = true,
    });
    defer result.deinit(allocator);
    const encoder = std.base64.standard.Encoder;
    const encoded = try allocator.alloc(u8, encoder.calcSize(result.png_bytes.len));
    defer allocator.free(encoded);
    _ = encoder.encode(encoded, result.png_bytes);
    const tile = result.rect;
    try w.print("<image data-kind=\"native-wide-gamut-raster\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,", .{
        tile.left, tile.top, tile.right - tile.left, tile.bottom - tile.top,
    });
    try w.writeAll(encoded);
    try w.writeAll("\"/>\n");
    return true;
}

const wide_stroke_prefix = @import("wide_stroke_prefix.zig");

fn prefixGlyphInk(state: *wide_stroke_prefix.State, fonts: ?*const TrustedFonts, g: OutlinePlacement) !void {
    const stop = error.UnprovedWideStrokeBackdrop;
    const face = (fonts orelse return stop).faceAt(g.face_id) orelse return stop;
    const gid = g.glyph_id orelse try face.glyph(g.byte);
    const hull = (try face.outlines.designBounds(gid)) orelse return;
    const factor = g.font_px / @as(f64, @floatFromInt(face.metrics.units_per_em));
    const x = deviceOffset(g.x_64) + @as(f64, @floatFromInt(g.x_sub64)) / 65536;
    const y = deviceOffset(g.y_64);
    const left = x + @as(f64, @floatFromInt(hull.x_min)) * factor;
    const top = y - @as(f64, @floatFromInt(hull.y_max)) * factor;
    const width = @as(f64, @floatFromInt(@as(i32, hull.x_max) - hull.x_min)) * factor;
    const height = @as(f64, @floatFromInt(@as(i32, hull.y_max) - hull.y_min)) * factor;
    state.unknown(boundedInkRect(left - 1, top - 1, width + 2, height + 2));
}

fn centreStrips(b: RoundedContour) [2]?wide_stroke_prefix.Rect {
    for (b.radii) |corner| {
        if (!std.math.isFinite(corner.x) or !std.math.isFinite(corner.y) or corner.x < 0 or corner.y < 0)
            return .{ null, null };
    }
    const lx = @max(b.radii[0].x, b.radii[3].x);
    const rx = @max(b.radii[1].x, b.radii[2].x);
    const ty = @max(b.radii[0].y, b.radii[1].y);
    const by = @max(b.radii[2].y, b.radii[3].y);
    return .{
        wide_stroke_prefix.interior(b.x, b.y, b.w, b.h, .{ @max(1, lx), 1, @max(1, rx), 1 }),
        wide_stroke_prefix.interior(b.x, b.y, b.w, b.h, .{ 1, @max(1, ty), 1, @max(1, by) }),
    };
}

fn provesCentre(tile: wide_stroke_prefix.Rect, contour: RoundedContour) bool {
    for (centreStrips(contour)) |maybe| if (maybe) |rect| {
        if (wide_stroke_prefix.contains(rect, tile)) return true;
    };
    return false;
}

fn sameVerticalVisiblePort(box: layout.Box, options: layout.Options) bool {
    const expected = layout.clipVertical(box.rect, box.precise, options.height, options.scroll_y) orelse return false;
    return box.visible != null and std.meta.eql(box.visible.?, expected.rect) and std.meta.eql(box.visible_precise, expected.precise);
}

fn widePreBounds(r: layout.Rect) ?wide_stroke_prefix.Rect {
    return .{
        .left = std.math.cast(i32, r.x) orelse return null,
        .top = std.math.cast(i32, r.y) orelse return null,
        .right = std.math.cast(i32, @as(u64, r.x) + r.width) orelse return null,
        .bottom = std.math.cast(i32, @as(u64, r.y) + r.height) orelse return null,
    };
}

fn writeWidePreBand(w: *std.Io.Writer, canvas: [4]f32, band: WidePreBand, rects: []const Instance, events: []const PaintEvent, fonts: ?*const TrustedFonts) !void {
    const device = &band.device;
    const prior = try replayWideStrokePrior(widePreBounds(device.full) orelse return error.UnprovedWidePreBand, canvas, rects, events, fonts);
    const colors = try device.settle(prior);
    const full = device.full;
    const edge = device.edge;
    if (edge.width >= full.width) return error.UnprovedWidePreBand;
    // Disjoint native integer device bands: an opaque rail overwrites the
    // background. No stored image and no overlapping seams are emitted.
    const start = full.x + edge.width;
    try w.print("<rect data-kind=\"owned-pre-highlight\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"#{s}\"/>\n", .{ start, full.y, full.width - edge.width, full.height, std.fmt.bytesToHex(colors[0], .lower) });
    try w.print("<rect data-kind=\"owned-pre-highlight-rail\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"#{s}\"/>\n", .{ edge.x, edge.y, edge.width, edge.height, std.fmt.bytesToHex(colors[1], .lower) });
}

fn replayWideStrokePrior(tile: wide_stroke_prefix.Rect, canvas: [4]f32, rects: []const Instance, events: []const PaintEvent, fonts: ?*const TrustedFonts) ![3]u8 {
    const stop = error.UnprovedWideStrokeBackdrop;
    var state: wide_stroke_prefix.State = .{ .aperture = tile, .known = if (canvas[3] == 1) toRgb8(canvas) else null };
    var e: usize = 0;
    if (rects.len + events.len > 8192) return stop;
    for (0..rects.len + 1) |i| {
        while (e < events.len and events[e].before_rect == i) : (e += 1) {
            const material = events[e].material;
            switch (material) {
                .open_group, .open_rounded_svg_group, .open_scroll_glyph_clip => try state.push(false),
                .open_scale_group => try state.push(true),
                .close_group, .close_scroll_glyph_clip, .close_scale_group => try state.pop(),
                .rounded => |p| {
                    const b = p.outer;
                    const touched = boundedInkRect(b.x - 1, b.y - 1, b.w + 2, b.h + 2) orelse return stop;
                    if (p.inner) |hole| {
                        // The actual writer uses even-odd on this closed
                        // outer+inner pair. A tile wholly inside both
                        // exact centers has no possible antialias ink.
                        if (provesCentre(tile, b) and provesCentre(tile, hole)) continue;
                        state.unknown(touched);
                        continue;
                    }
                    if (p.color[3] != 1) {
                        state.unknown(touched);
                        continue;
                    }
                    // Both center strips are wholly inside the actual
                    // emitted contour, independent of its corner AA.
                    const vertical, const horizontal = centreStrips(b);
                    // Try both from the same real entering state. A failed
                    // first description must not invalidate a valid second.
                    var vertical_state = state;
                    if (vertical) |core| vertical_state.coverOpaque(core, touched, toRgb8(p.color)) else vertical_state.unknown(touched);
                    if (vertical_state.known != null) {
                        state = vertical_state;
                    } else if (horizontal) |core| {
                        state.coverOpaque(core, touched, toRgb8(p.color));
                    } else state = vertical_state;
                },
                .glyph => |g| try prefixGlyphInk(&state, fonts, g),
                .svg => |g| {
                    if (g.graphic.cover) {
                        state.unknown(null);
                        continue;
                    }
                    const x = if (g.horizontal) |h| deviceOffset(h.x_px64) else @as(f64, @floatFromInt(g.rect.x));
                    const width = if (g.horizontal) |h| deviceOffset(h.width_px64) else @as(f64, @floatFromInt(g.rect.width));
                    const y = deviceOffset(g.vertical.y_64) - @as(f64, @floatFromInt(g.scroll_y));
                    state.unknown(boundedInkRect(x - 1, y - 1, width + 2, deviceOffset(g.vertical.height_64) + 2));
                },
                .ordered_plate => |p| state.unknown(p.bounds),
                .wide_pre_band => |band| state.unknown(widePreBounds(band.device.full)),
                .pattern_rect => |p| state.unknown(boundedInkRect(deviceOffset(p.x) - 1, deviceOffset(p.y) - 1, deviceOffset(p.w) + 2, deviceOffset(p.h) + 2)),
                .underline => |p| state.unknown(boundedInkRect(deviceOffset(p.x_64) - 1, @as(f64, @floatFromInt(p.y)) - 1, deviceOffset(p.width_64) + 2, @as(f64, @floatFromInt(p.thickness)) + 2)),
                .border => |p| {
                    var min_x = p.points[0].x;
                    var max_x = min_x;
                    var min_y = p.points[0].y;
                    var max_y = min_y;
                    for (p.points[1..]) |q| {
                        min_x = @min(min_x, q.x);
                        max_x = @max(max_x, q.x);
                        min_y = @min(min_y, q.y);
                        max_y = @max(max_y, q.y);
                    }
                    state.unknown(boundedInkRect(deviceOffset(min_x) - 1, deviceOffset(min_y) - 1, deviceOffset(max_x - min_x) + 2, deviceOffset(max_y - min_y) + 2));
                },
                else => state.unknown(null),
            }
        }
        if (i == rects.len) break;
        switch (backdropRect(rects[i])) {
            .opaque_integer_rect => |p| state.coverOpaque(p.bounds, p.bounds, p.ink),
            .unproved => |p| state.unknown(p),
        }
    }
    if (e != events.len) return stop;
    return state.finish();
}

/// Unlike CSS/SVG serialized opacity, this path carries the actual
/// unquantized source from its bound paint event through device strokes to
/// the exact preceding opaque substrate. Unknown effects, inexact clipping
/// and unresolved cubic subdivision never fall through to byte-alpha SVG.
fn writeOwnedWideStroke(w: *std.Io.Writer, allocator: std.mem.Allocator, options: layout.Options, canvas: [4]f32, svg: SvgPaint, rects: []const Instance, events: []const PaintEvent, fonts: ?*const TrustedFonts) !void {
    const stop = error.UnprovedWideStrokeOwner;
    const auth = svg.wide_stroke orelse return stop;
    const g = svg.graphic;
    const box = auth.rect;
    if (g.count != 1 or g.start >= svg.page.svg_path_count or svg.scroll_y != 0 or options.scroll_y != 0 or svg.inline_strut or
        svg.positioned_clip != null or g.owned_inline_root_clip or g.cover or g.rounded_clip_owner != null or
        g.rounded_followed_by_label != null or g.clipped_label_index != null or
        @mod(box.x, 64) != 0 or @mod(box.y, 64) != 0 or @mod(box.width, 64) != 0 or @mod(box.height, 64) != 0)
        return stop;
    const x = box.x / 64;
    const y = box.y / 64;
    const width = box.width / 64;
    const height = box.height / 64;
    if (width == 0 or height == 0 or width > 64 or height > 64 or @as(u64, x) + width > options.width or @as(u64, y) + height > options.height or
        svg.vertical.y_64 != box.y or svg.vertical.height_64 != box.height or
        (if (svg.horizontal) |h| h.x_px64 != box.x or h.width_px64 != box.width else svg.rect.x != x or svg.rect.width != width) or
        g.view_box.x != 0 or g.view_box.y != 0 or g.view_box.width != @as(f64, @floatFromInt(width)) or g.view_box.height != @as(f64, @floatFromInt(height)))
        return stop;
    const path = svg.page.svg_paths[g.start];
    const line = path.stroke orelse return stop;
    if (line.width != 1 or line.cap != .butt or line.join != .miter or path.fill.a != 0 or path.vector_lab != null or
        path.shape_hint != .auto or path.translation.active() or path.oval_index != null)
        return stop;
    var segments: [64]intake.SvgSymbols.PathSegment = undefined;
    const decoded = try intake.SvgSymbols.decodePath(svg.page.svgPathData(path), &segments);
    const taps = try allocator.alloc(intake.OrderedStrokeTaps.Tap, 4096);
    defer allocator.free(taps);
    const native = try intake.OrderedStrokeTaps.gather(decoded, @intCast(width), @intCast(height), intake.OrderedStrokeTaps.quarterAtOnePhysicalPixel(), taps);

    const tile: backdrop_witness.Rect = .{
        .left = std.math.cast(i32, x) orelse return stop,
        .top = std.math.cast(i32, y) orelse return stop,
        .right = std.math.cast(i32, @as(u64, x) + width) orelse return stop,
        .bottom = std.math.cast(i32, @as(u64, y) + height) orelse return stop,
    };
    const prior = try replayWideStrokePrior(tile, canvas, rects, events, fonts);
    const source = auth.ink.opaqueSdrSourceOver() orelse return stop;
    const rgb = try allocator.alloc([3]u8, @as(usize, width) * height);
    defer allocator.free(rgb);
    @memset(rgb, prior);
    for (native) |tap| {
        const at = @as(usize, tap.y) * width + tap.x;
        rgb[at] = source.sample(rgb[at], @as(u16, tap.coverage) * 257) orelse return stop;
    }
    const png = try conic_png.encodeOpaqueTile(allocator, rgb, width, height);
    defer allocator.free(png);
    const encoder = std.base64.standard.Encoder;
    const b64 = try allocator.alloc(u8, encoder.calcSize(png.len));
    defer allocator.free(b64);
    _ = encoder.encode(b64, png);
    try w.print("<image data-kind=\"native-wide-gamut-raster\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,", .{ x, y, width, height });
    try w.writeAll(b64);
    try w.writeAll("\"/>\n");
    std.debug.print("Tailwind attached wide stroke source={d} box={d} rank={d} device={d},{d},{d},{d} prior={any} ordered_taps={d} (not a complete frame)\n", .{
        auth.node, auth.box_id, auth.actual_rank, x, y, width, height, prior, native.len,
    });
}

fn writeNativePaintSvg(w: *std.Io.Writer, allocator: std.mem.Allocator, options: layout.Options, canvas: [4]f32, rects: []const Instance, placed: []const PaintEvent, fonts: ?*const TrustedFonts, replay: ?*SvgInkReplay) !void {
    try w.print(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {d} {d}\" width=\"{d}\" height=\"{d}\">\n" ++
            "<defs><clipPath id=\"viewport\"><rect width=\"{d}\" height=\"{d}\"/></clipPath>\n",
        .{ options.width, options.height, options.width, options.height, options.width, options.height },
    );
    var defined: [native_text.max_face_id][95]bool = @splat(@splat(false));
    var drawable: [native_text.max_face_id][95]bool = @splat(@splat(false));
    var grid_defined: [burin.font_data.GLYPH_COUNT]bool = @splat(false);
    for (rects) |r| if (r.kind == @backingInt(Kind.glyph)) {
        const j = try legacyIndex(r);
        if (grid_defined[j]) continue;
        try emitLegacyGlyphDef(w, j);
        grid_defined[j] = true;
    };
    var unicode_defined: std.AutoHashMapUnmanaged(u32, bool) = .empty;
    defer unicode_defined.deinit(allocator);
    var scratch: [4096]native_text.Segment = undefined;
    for (placed) |event| {
        const glyph = switch (event.material) {
            .glyph => |g| g,
            else => continue,
        };
        if (glyph.face_id < 1 or glyph.face_id > native_text.max_face_id) return error.InvalidTrustedGlyph;
        const face = (fonts orelse return error.TrustedFontBindingMissing).faceAt(glyph.face_id) orelse return error.TrustedFontBindingMissing;
        if (glyph.glyph_id) |glyph_id| {
            const key = outlinedKey(glyph);
            if (unicode_defined.contains(key)) continue;
            if (glyph_id == 0 or unicode_defined.count() == 512) return error.InvalidTrustedGlyph;
            const segments = try face.outlines.glyphSegments(glyph_id, &scratch);
            try unicode_defined.put(allocator, key, segments.len != 0);
            if (segments.len == 0) continue;
            try w.print("<path id=\"nu{d}-{d}\" d=\"", .{ glyph.face_id, glyph_id });
            try writeGlyphOutline(w, segments);
        } else {
            if (glyph.byte < 0x20 or glyph.byte > 0x7e) return error.InvalidTrustedGlyph;
            const i = glyph.face_id - 1;
            const j = glyph.byte - 0x20;
            if (defined[i][j]) continue;
            defined[i][j] = true;
            const segments = try face.outlines.glyphSegments(try face.glyph(glyph.byte), &scratch);
            if (segments.len == 0) continue;
            drawable[i][j] = true;
            try w.print("<path id=\"nt{d}-{d}\" d=\"", .{ glyph.face_id, glyph.byte });
            try writeGlyphOutline(w, segments);
        }
    }
    try w.print("</defs>\n<rect width=\"{d}\" height=\"{d}\" fill=\"#{s}\"/>\n<g clip-path=\"url(#viewport)\">\n", .{ options.width, options.height, colorHex(canvas) });
    var p: usize = 0;
    var scopes: owned_effect_stream.Cursor = .{};
    var observed_ink: ?SvgInkWitness = null;
    var observed_owner = false;
    var ink_duplicate = false;
    var in_group = false;
    var in_scroll_clip = false;
    var scale_depth: usize = 0;
    var scale_stack: [cascade.ScalePaint.max_depth]*const cascade.ScalePaint.Group = undefined;
    var conic_pixels: u32 = 0;
    var aperture_conic_pixels: usize = 0;
    var layered_pixels: u64 = 0;
    for (0..rects.len + 1) |i| {
        while (p < placed.len and placed[p].before_rect == i) : (p += 1) {
            const evt = placed[p];
            _ = try scopes.visit(p, evt.before_rect, rects.len, evt.scopeStep(), evt.owner);
            if (in_scroll_clip and placed[p].material != .glyph and placed[p].material != .close_scroll_glyph_clip)
                return error.UnsupportedOwnedScrollGlyphClip;
            if (scale_depth != 0) switch (evt.material) {
                .open_scale_group, .close_scale_group, .signed_scale_solid, .signed_scale_svg => {},
                else => return error.UnprovedScalePaintMaterial,
            };
            switch (placed[p].material) {
                .open_scale_group => |group| {
                    if (in_group or in_scroll_clip or scale_depth == scale_stack.len) return error.UnprovedScalePaintInterval;
                    try cascade.ScalePaint.open(w, group.*, p);
                    scale_stack[scale_depth] = group;
                    scale_depth += 1;
                },
                .close_scale_group => |group| {
                    if (scale_depth == 0 or scale_stack[scale_depth - 1] != group) return error.UnprovedScalePaintOwner;
                    try cascade.ScalePaint.close(w, group.*);
                    scale_depth -= 1;
                },
                .signed_scale_solid => |fill| {
                    if (scale_depth == 0) return error.UnprovedScalePaintOwner;
                    try cascade.ScalePaint.solid(w, fill.rect, fill.rgba);
                },
                .signed_scale_svg => |svg| {
                    if (scale_depth == 0) return error.UnprovedScalePaintOwner;
                    try writeSignedScaleSvg(w, svg);
                },
                .glyph => |g| {
                    if (g.glyph_id != null) {
                        if (!(unicode_defined.get(outlinedKey(g)) orelse return error.InvalidTrustedGlyph)) continue;
                    } else if (!drawable[g.face_id - 1][g.byte - 0x20]) continue;
                    const face = (fonts orelse return error.TrustedFontBindingMissing).faceAt(g.face_id) orelse return error.TrustedFontBindingMissing;
                    const scale = g.font_px / (@as(f64, @floatFromInt(face.metrics.units_per_em)) * 2);
                    try w.print("<use data-kind=\"trusted-glyph\" href=\"#{s}{d}-{d}\" transform=\"translate({d:.5} {d:.5}) scale({d:.8} {d:.8})\" fill=\"#{s}\"", .{
                        if (g.glyph_id != null) "nu" else "nt", g.face_id, g.glyph_id orelse @as(u16, g.byte), @as(f64, @floatFromInt(g.x_64)) / 64 + @as(f64, @floatFromInt(g.x_sub64)) / 65536,
                        @as(f64, @floatFromInt(g.y_64)) / 64,   scale,     -scale,                             colorHex(g.color),
                    });
                    try writeFillAlpha(w, g.color[3]);
                    try w.writeAll("/>\n");
                },
                .svg => |entry| {
                    if (entry.wide_stroke != null) {
                        if (in_group or in_scroll_clip or replay != null) return error.UnprovedWideStrokeOwner;
                        try writeOwnedWideStroke(w, allocator, options, canvas, entry, rects[0..i], placed[0..p], fonts);
                        continue;
                    }
                    var svg = entry;
                    // This narrow root clip does not supply any nested
                    // overlay, rounded, opacity or filter clip authority.
                    if (in_group or in_scroll_clip) svg.positioned_clip = null;
                    const owner = if (svg.positioned_clip != null) try positionedSvgOwner(svg, options) else null;
                    if (try writeIntegralGamutSvg(w, svg, in_group)) continue;
                    const painted_first = try writeWideGamutSvgFirst(w, allocator, options, canvas, svg, rects[0..i], placed[0..p], in_group);
                    const matches_owner = if (replay) |query| if (owner) |used| std.meta.eql(query.owner, used.source) else false else false;
                    var layers: SvgInkLayers = .{};
                    try writeSvgGraphic(w, svg, p, painted_first, if (matches_owner) &layers else null);
                    if (matches_owner) {
                        if (observed_owner) ink_duplicate = true else if (layers.complete and layers.count != 0) {
                            const used = owner.?;
                            observed_ink = .{ .owner = used.source, .clip = used.device, .layers = layers, .event_ordinal = p, .before_rect = i };
                        }
                        observed_owner = true;
                    }
                },
                .root_uniform_backdrop => |filter| {
                    if (p != 0 or i != 0 or in_group or filter.owner == 0 or filter.width != options.width or filter.height > options.height)
                        return error.UnsupportedBackdropFilterPaint;
                    const backdrop_color = [4]f32{ float(filter.ink[0]) / 255, float(filter.ink[1]) / 255, float(filter.ink[2]) / 255, 1 };
                    // This is the actual clipped filtered root contribution
                    // before the ordinary owner fill, not that fill itself.
                    try w.print("<rect data-kind=\"native-uniform-backdrop\" data-owner=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"#{s}\"/>\n", .{ filter.owner, filter.width, filter.height, colorHex(backdrop_color) });
                },
                .card_raster => |tile| {
                    const png = try conic_png.encodeRgbaTile(allocator, tile.pixels, tile.width, tile.height);
                    defer allocator.free(png);
                    const encoder = std.base64.standard.Encoder;
                    const b64 = try allocator.alloc(u8, encoder.calcSize(png.len));
                    defer allocator.free(b64);
                    _ = encoder.encode(b64, png);
                    try w.writeAll(switch (tile.kind) {
                        .grid_card => "<image data-kind=\"native-indexed-png\" x=\"",
                        .literal_img => "<image data-kind=\"native-html-img-indexed-png\" x=\"",
                    });
                    try writePoint64(w, tile.dest.x);
                    try w.writeAll("\" y=\"");
                    try writePoint64(w, @as(i64, tile.dest.y) - @as(i64, tile.scroll) * 64);
                    try w.writeAll("\" width=\"");
                    try writePoint64(w, tile.dest.width);
                    try w.writeAll("\" height=\"");
                    try writePoint64(w, tile.dest.height);
                    try w.writeAll("\" preserveAspectRatio=\"none\" href=\"data:image/png;base64,");
                    try w.writeAll(b64);
                    try w.writeAll("\"/>\n");
                },
                .integral_svg_mask => |mask| try native_integral_mask_paint.write(w, allocator, mask, canvas, .{
                    .in_group = in_group,
                    .rect_count = rects.len,
                    .placed_count = placed.len,
                    .viewport_width = options.width,
                    .viewport_height = options.height,
                }),
                .svg_rect2 => |scope| {
                    if (in_group or canvas[3] != 1 or rects.len != 0 or placed.len != 1) return error.UnprovedSvgRectScope;
                    const backdrop: [3]u8 = .{ @intFromFloat(@round(canvas[0] * 255)), @intFromFloat(@round(canvas[1] * 255)), @intFromFloat(@round(canvas[2] * 255)) };
                    const raster = try intake.SvgRectSource.raster(allocator, scope.*);
                    var rgb: [24 * 24][3]u8 = undefined;
                    for (raster.alpha, raster.premultiplied_white, 0..) |alpha, source_channel, px| {
                        for (backdrop, 0..) |bg, c|
                            rgb[px][c] = source_channel + @as(u8, @intCast((@as(u32, bg) * (256 - @as(u32, alpha))) >> 8));
                    }
                    const png = try conic_png.encodePeelRgb(allocator, &rgb, 24, 24);
                    defer allocator.free(png);
                    const enc = std.base64.standard.Encoder;
                    const b64 = try allocator.alloc(u8, enc.calcSize(png.len));
                    defer allocator.free(b64);
                    _ = enc.encode(b64, png);
                    try w.print("<image data-kind=\"native-svg-rect2\" x=\"{d}\" y=\"{d}\" width=\"24\" height=\"24\" href=\"data:image/png;base64,{s}\"/>\n", .{ @as(u32, @intFromFloat(scope.host.x)), @as(u32, @intFromFloat(scope.host.y)), b64 });
                },
                .peel10 => |owned| {
                    if (in_group or canvas[3] != 1 or rects.len != 0 or placed.len != 1) return error.UnprovedCalibratedPeelScope;
                    const backdrop: [3]u8 = .{ @intFromFloat(@round(canvas[0] * 255)), @intFromFloat(@round(canvas[1] * 255)), @intFromFloat(@round(canvas[2] * 255)) };
                    const raster = try @import("peel10.zig").paint(allocator, owned.plan, options.width, options.height, .{ .source_draws = 1 }, .{ owned.ink.r, owned.ink.g, owned.ink.b }, backdrop);
                    defer allocator.free(raster.alpha);
                    defer allocator.free(raster.rgb);
                    const png = try conic_png.encodePeelRgb(allocator, raster.rgb, options.width, options.height);
                    defer allocator.free(png);
                    const encoder = std.base64.standard.Encoder;
                    const b64 = try allocator.alloc(u8, encoder.calcSize(png.len));
                    defer allocator.free(b64);
                    _ = encoder.encode(b64, png);
                    try w.print("<image data-kind=\"native-calibrated-peel10\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,{s}\"/>\n", .{ options.width, options.height, b64 });
                },
                .local_polygon => |clip| {
                    if (in_group) return error.UnsupportedClipPathGeometry;
                    const rect = clip.rect;
                    if (canvas[3] != 1) return error.UnsupportedClipPathGeometry;
                    const backdrop: [3]u8 = .{
                        @intFromFloat(@round(canvas[0] * 255)),
                        @intFromFloat(@round(canvas[1] * 255)),
                        @intFromFloat(@round(canvas[2] * 255)),
                    };
                    const png = try conic_png.encodeLocalPolygon(allocator, clip.geometry, .{ clip.ink.r, clip.ink.g, clip.ink.b }, backdrop, rect.width, rect.height);
                    defer allocator.free(png);
                    const encoder = std.base64.standard.Encoder;
                    const b64 = try allocator.alloc(u8, encoder.calcSize(png.len));
                    defer allocator.free(b64);
                    _ = encoder.encode(b64, png);
                    try w.print("<image data-kind=\"native-local-polygon\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,{s}\"/>\n", .{ rect.x, rect.y, rect.width, rect.height, b64 });
                },
                .diagonal_linear => |event| {
                    if (in_group or event.paint.index >= event.page.diagonal_gradient_count) return error.LayeredRasterLimit;
                    const paint = event.paint;
                    const rect = paint.rect;
                    layered_pixels += @as(u64, rect.width) * rect.height;
                    if (layered_pixels > 600_000) return error.LayeredRasterLimit;
                    const png = try conic_png.encodeDiagonalLinear(allocator, event.page.diagonal_gradients[paint.index], rect.width, rect.height, rect.x, rect.y);
                    defer allocator.free(png);
                    const encoder = std.base64.standard.Encoder;
                    const encoded = try allocator.alloc(u8, encoder.calcSize(png.len));
                    defer allocator.free(encoded);
                    _ = encoder.encode(encoded, png);
                    try w.print("<image data-kind=\"native-diagonal-linear-raster\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,{s}\"/>\n", .{ rect.x, rect.y, rect.width, rect.height, encoded });
                },
                .layered => |layered| {
                    // Non-local/group dither phases are not inferred.
                    if (in_group) return error.LayeredRasterLimit;
                    const rect = layered.rect;
                    layered_pixels += @as(u64, rect.width) * rect.height;
                    if (layered_pixels > 600_000) return error.LayeredRasterLimit;
                    const png = try conic_png.encodeLayered(allocator, layered.value, rect.width, rect.height, rect.x, rect.y);
                    defer allocator.free(png);
                    const encoder = std.base64.standard.Encoder;
                    const encoded = try allocator.alloc(u8, encoder.calcSize(png.len));
                    defer allocator.free(encoded);
                    _ = encoder.encode(encoded, png);
                    try w.print("<image data-kind=\"native-layered-raster\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" href=\"data:image/png;base64,{s}\"/>\n", .{ rect.x, rect.y, rect.width, rect.height, encoded });
                },
                .owned_rgb8 => |entry| {
                    if (in_group or in_scroll_clip or options.scroll_y != 0) return error.UnprovedOwnedRgb8Background;
                    try writeOwnedRgb8(w, allocator, entry.paint, entry.page.rgb8_background_source[0..entry.page.rgb8_background_size]);
                },
                .ordered_plate => |plate| try writeOrderedPlate(w, allocator, canvas, plate, rects[0..i], placed[0..p], fonts orelse return error.UnprovedNativePlate, in_group),
                .wide_pre_band => |band| {
                    if (in_group or in_scroll_clip or scale_depth != 0 or options.scroll_y != 0)
                        return error.UnprovedWidePreBand;
                    try writeWidePreBand(w, canvas, band, rects[0..i], placed[0..p], fonts);
                },
                .conic => |c| {
                    const rect = if (c.paint.aperture) |used| r: {
                        if (c.scroll != 0 or in_group or in_scroll_clip or c.paint.radius != 0 or
                            @as(u64, used.crop.x) + used.crop.w > options.width or
                            @as(u64, used.crop.y) + used.crop.h > options.height)
                            return error.ConicRasterLimit;
                        break :r layout.Rect{ .x = used.crop.x, .y = used.crop.y, .width = used.crop.w, .height = used.crop.h };
                    } else c.paint.rect;
                    if (c.paint.aperture == null) {
                        conic_pixels += rect.width * rect.height;
                        if (conic_pixels > 131072) return error.ConicRasterLimit;
                    } else if (aperture_conic_pixels != 0) return error.ConicRasterLimit else {
                        aperture_conic_pixels = rect.width * rect.height;
                    }
                    const png = if (c.paint.aperture) |used|
                        try conic_png.encodeAperture(allocator, c.paint.gradient, used)
                    else
                        try conic_png.encode(allocator, c.paint.gradient, rect.width, rect.height);
                    defer allocator.free(png);
                    const encoder = std.base64.standard.Encoder;
                    const base64 = try allocator.alloc(u8, encoder.calcSize(png.len));
                    defer allocator.free(base64);
                    _ = encoder.encode(base64, png);
                    const y = @as(i64, rect.y) - @as(i64, c.scroll);
                    if (c.paint.radius != 0) {
                        try w.print("<clipPath id=\"conic-clip-{d}\"><rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" rx=\"{d}\"/></clipPath>\n", .{
                            c.id, rect.x, y, rect.width, rect.height, c.paint.radius,
                        });
                    }
                    try w.print("<image data-kind=\"native-conic-raster\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\"", .{ rect.x, y, rect.width, rect.height });
                    if (c.paint.radius != 0) try w.print(" clip-path=\"url(#conic-clip-{d})\"", .{c.id});
                    try w.writeAll(" href=\"data:image/png;base64,");
                    try w.writeAll(base64);
                    try w.writeAll("\"/>\n");
                },
                .inline_band => |stripe| {
                    const stripe_paint = stripe.paint;
                    const color: cascade.Color = .{ .r = stripe_paint.color[0], .g = stripe_paint.color[1], .b = stripe_paint.color[2], .a = stripe_paint.color[3] };
                    const left = @floor(stripe_paint.rect.x + 0.5);
                    const right = @floor(stripe_paint.rect.x + stripe_paint.rect.w + 0.5);
                    const top = @floor(stripe_paint.rect.y + 0.5);
                    const bottom = @floor(stripe_paint.rect.y + stripe_paint.rect.h + 0.5);
                    try w.print("<rect data-kind=\"inline-hard-band\" x=\"{d:.8}\" y=\"{d:.8}\" width=\"{d:.8}\" height=\"{d:.8}\" fill=\"#{s}\"/>\n", .{
                        left, top - @as(f64, @floatFromInt(stripe.scroll)), right - left, bottom - top, colorHex(colorOf(color)),
                    });
                },
                .orthogonal_overlay => |paint| {
                    const r = paint.geometry.rect;
                    const x = @divFloor(@as(i64, r.x) + 32, 64);
                    const y = @divFloor(@as(i64, r.y) + 32, 64) - paint.scroll;
                    const x2 = @divFloor(@as(i64, r.x) + r.width + 32, 64);
                    const y2 = @divFloor(@as(i64, r.y) + r.height + 32, 64) - paint.scroll;
                    try w.print("<defs><clipPath id=\"orthogonal-{d}\"><polygon points=\"", .{paint.id});
                    for (paint.geometry.clip.points[0..paint.geometry.clip.count]) |point| {
                        const fx = @as(f64, @floatFromInt(point.x_640000)) / 640000.0;
                        const fy = @as(f64, @floatFromInt(point.y_640000)) / 640000.0 - @as(f64, @floatFromInt(paint.scroll));
                        try w.print("{d:.8},{d:.8} ", .{ fx, fy });
                    }
                    try w.print("\"/></clipPath></defs><rect data-kind=\"clipped-orthogonal-overlay\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"#{s}\" clip-path=\"url(#orthogonal-{d})\"/>\n", .{ x, y, x2 - x, y2 - y, colorHex(colorOf(paint.geometry.color)), paint.id });
                },
                .underline => |u| {
                    try w.writeAll("<rect data-kind=\"trusted-underline\" x=\"");
                    try writePoint64(w, u.x_64);
                    try w.print("\" y=\"{d}\" width=\"", .{u.y});
                    try writePoint64(w, u.width_64);
                    try w.print("\" height=\"{d}\"", .{u.thickness});
                    switch (u.color) {
                        .rgba => |rgba| {
                            const legacy = colorOf(rgba);
                            try w.print(" fill=\"#{s}\"", .{colorHex(legacy)});
                            try writeFillAlpha(w, legacy[3]);
                        },
                        .lab => |lab| try @import("underline_lab_svg.zig").writeFill(w, lab),
                    }
                    try w.writeAll("/>\n");
                },
                .rounded => |paint| {
                    try w.print("<path data-kind=\"rounded-box\" fill=\"#{s}\" fill-rule=\"evenodd\"", .{colorHex(paint.color)});
                    try writeFillAlpha(w, paint.color[3]);
                    try w.writeAll(" d=\"");
                    try writeRoundedContour(w, paint.outer);
                    if (paint.inner) |inner| try writeRoundedContour(w, inner);
                    try w.writeAll("\"/>\n");
                },
                .same_owner_cta_fill => |pill| {
                    try owned_rounded_inset.writePill(w, pill);
                    try w.writeByte('\n');
                },
                .same_owner_rounded_inset => |coverage| {
                    // Different from a rounded even-odd border. Preserve
                    // the same-owner position with no promoted SVG layer.
                    try owned_rounded_inset.writeProbeSvg(w, coverage, @intCast(p), options.width, options.height);
                    try w.writeByte('\n');
                },
                .repeat_diagonal => |r| {
                    // At 1x the certified tile's coincident repeat tie is
                    // the later transparent stop. One pixel is colored per row.
                    try w.print("<defs><pattern id=\"p{d}\" patternUnits=\"userSpaceOnUse\" x=\"{d}\" y=\"{d}\" width=\"10\" height=\"10\" viewBox=\"0 0 10 10\"><path fill=\"#{s}\"", .{
                        p, r.x, r.y - r.scroll, colorHex(r.tint),
                    });
                    try writeFillAlpha(w, r.tint[3]);
                    try w.writeAll(" d=\"");
                    for (0..10) |row| {
                        const x = (18 - row) % 10;
                        try w.print("M{d} {d}h1v1h-1z", .{ x, row });
                    }
                    try w.print("\"/></pattern></defs><rect data-kind=\"repeating-diagonal\" x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"url(#p{d})\"/>\n", .{
                        r.clip.x, @as(i64, r.clip.y) - r.scroll, r.clip.width, r.clip.height, p,
                    });
                },
                .pattern_rect => |r| {
                    try w.writeAll(if (r.dotted) "<rect data-kind=\"dotted-border\" x=\"" else "<rect data-kind=\"dashed-border\" x=\"");
                    try writePoint64(w, r.x);
                    try w.writeAll("\" y=\"");
                    try writePoint64(w, r.y);
                    try w.writeAll("\" width=\"");
                    try writePoint64(w, r.w);
                    try w.writeAll("\" height=\"");
                    try writePoint64(w, r.h);
                    try w.print("\" fill=\"#{s}\"", .{colorHex(r.color)});
                    try writeFillAlpha(w, r.color[3]);
                    try w.writeAll("/>\n");
                },
                .border => |b| {
                    try w.print("<polygon data-kind=\"border-side\" fill=\"#{s}\"", .{colorHex(b.color)});
                    try writeFillAlpha(w, b.color[3]);
                    try w.writeAll(" points=\"");
                    for (b.points) |xy| {
                        try writePoint64(w, xy.x);
                        try w.writeByte(',');
                        try writePoint64(w, xy.y);
                        try w.writeByte(' ');
                    }
                    try w.writeAll("\"/>\n");
                },
                .open_scroll_glyph_clip => |clip_scope| {
                    const r = clip_scope.box;
                    if (in_group or in_scroll_clip) return error.UnsupportedOwnedScrollGlyphClip;
                    in_scroll_clip = true;
                    try w.print("<clipPath id=\"scroll-glyph-{d}\" clipPathUnits=\"userSpaceOnUse\"><rect x=\"", .{p});
                    try writePoint64(w, r[0]);
                    try w.writeAll("\" y=\"");
                    try writePoint64(w, r[1]);
                    try w.writeAll("\" width=\"");
                    try writePoint64(w, r[2]);
                    try w.writeAll("\" height=\"");
                    try writePoint64(w, r[3]);
                    try w.writeByte('"');
                    if (clip_scope.radius != 0) try w.print(" rx=\"{d:.6}\"", .{clip_scope.radius});
                    try w.print("/></clipPath><g data-kind=\"owned-scroll-glyph-clip\" clip-path=\"url(#scroll-glyph-{d})\">\n", .{p});
                },
                .close_scroll_glyph_clip => {
                    if (!in_scroll_clip) return error.UnsupportedOwnedScrollGlyphClip;
                    in_scroll_clip = false;
                    try w.writeAll("</g>\n");
                },
                .open_rounded_svg_group => |svg| {
                    if (in_group) return error.UnsupportedRoundedSvgOwner;
                    try writeRoundedSvgOwnerOpen(w, svg, p, svg.graphic.rounded_clip_owner orelse return error.UnsupportedRoundedSvgOwner);
                    in_group = true;
                },
                .open_group => |opacity| {
                    if (in_group or !std.math.isFinite(opacity) or opacity < 0 or opacity >= 1)
                        return error.InconsistentOpacityGroup;
                    in_group = true;
                    try w.print("<g data-kind=\"isolated-opacity\" opacity=\"{d:.8}\">\n", .{opacity});
                },
                .close_group => {
                    if (!in_group) return error.InconsistentOpacityGroup;
                    in_group = false;
                    try w.writeAll("</g>\n");
                },
            }
        }
        if (in_scroll_clip) return error.UnsupportedOwnedScrollGlyphClip;
        if (i == rects.len) break;
        if (scale_depth != 0) return error.UnprovedScalePaintMaterial;
        const r = rects[i];
        if (r.kind == @backingInt(Kind.glyph)) {
            if (in_group or !r.clipEnabled() or r.fill_rgba[3] != 1) return error.UnsupportedTrustedPaint;
            const j = try legacyIndex(r);
            if (burin.font_data.GLYPHS[j].curve_len != 0) try w.print(
                "<use data-kind=\"glyph\" href=\"#grid{d}\" transform=\"translate({d:.1},{d:.1}) scale({d:.2},{d:.2})\" fill=\"#{s}\"/>\n",
                .{ j, r.rect[0], r.rect[1], r.rect[3], r.rect[3], colorHex(r.fill_rgba) },
            );
            continue;
        }
        if (r.kind != @backingInt(Kind.rect) or r.flags != 0 or r.border_width != 0)
            return error.UnsupportedTrustedPaint;
        if (r.rect[1] == @trunc(r.rect[1]) and r.rect[3] == @trunc(r.rect[3]))
            try w.print("<rect x=\"{d:.3}\" y=\"{d:.3}\" width=\"{d:.3}\" height=\"{d:.3}\" fill=\"#{s}\"", .{ r.rect[0], r.rect[1], r.rect[2], r.rect[3], colorHex(r.fill_rgba) })
        else
            try w.print("<rect x=\"{d:.3}\" y=\"{d:.6}\" width=\"{d:.3}\" height=\"{d:.6}\" fill=\"#{s}\"", .{ r.rect[0], r.rect[1], r.rect[2], r.rect[3], colorHex(r.fill_rgba) });
        try writeFillAlpha(w, r.fill_rgba[3]);
        try w.writeAll("/>\n");
    }
    if (p != placed.len or in_group or scale_depth != 0) return error.InconsistentTrustedPaintOrder;
    try scopes.finish(placed.len);
    try w.writeAll("</g></svg>\n");
    if (replay) |query| query.result = if (ink_duplicate) null else observed_ink;
}

const PaintQueue = struct {
    storage: []Instance,
    count: usize = 0,
    fn pushRect(self: *PaintQueue, rect: layout.Rect, fill: [4]f32, id: u32) !void {
        try self.push(.{
            .kind = @backingInt(Kind.rect),
            .rect = .{ float(rect.x), float(rect.y), float(rect.width), float(rect.height) },
            .fill_rgba = fill,
            .node_id = id,
        });
    }

    fn pushVerticalRect(self: *PaintQueue, rect: layout.Rect, precise: ?layout.VerticalGeometry, fill: [4]f32, id: u32) !void {
        const v = precise orelse return self.pushRect(rect, fill, id);
        try self.push(.{
            .kind = @backingInt(Kind.rect),
            .rect = .{ float(rect.x), float(v.y_64) / 64, float(rect.width), float(v.height_64) / 64 },
            .fill_rgba = fill,
            .node_id = id,
        });
    }

    fn push(self: *PaintQueue, value: Instance) !void {
        if (self.count == self.storage.len) return error.PaintLimit;
        var next = value;
        next.z_order = @intCast(self.count);
        next.assertValid();
        self.storage[self.count] = next;
        self.count += 1;
    }
};

fn float(value: anytype) f32 {
    return @floatFromInt(value);
}

fn writeFillAlpha(w: *std.Io.Writer, alpha: f32) !void {
    if (!std.math.isFinite(alpha) or alpha < 0 or alpha > 1) return error.UnsupportedTrustedPaint;
    if (alpha != 1) try w.print(" fill-opacity=\"{d:.8}\"", .{alpha});
}

fn colorOf(value: anytype) [4]f32 {
    return .{ float(value.r) / 255.0, float(value.g) / 255.0, float(value.b) / 255.0, float(value.a) / 255.0 };
}

fn paintBorder(queue: *PaintQueue, box: layout.Rect, width: u32, options: layout.Options, fill: [4]f32, id: u32) !void {
    if (width > box.width / 2 or width > box.height / 2) return error.InconsistentBorder;
    const middle = box.height - 2 * width;
    const edges = [_]layout.Rect{
        .{ .x = box.x, .y = box.y, .width = box.width, .height = width },
        .{ .x = box.x, .y = box.y + box.height - width, .width = box.width, .height = width },
        .{ .x = box.x, .y = box.y + width, .width = width, .height = middle },
        .{ .x = box.x + box.width - width, .y = box.y + width, .width = width, .height = middle },
    };
    // Clip each true document edge independently; scrolling must not invent a new border.
    for (edges) |edge| {
        const top = @max(edge.y, options.scroll_y);
        const bottom = @min(edge.y + edge.height, options.scroll_y + options.height);
        if (top < bottom) try queue.pushRect(.{
            .x = edge.x,
            .y = top - options.scroll_y,
            .width = edge.width,
            .height = bottom - top,
        }, fill, id);
    }
}

test "actual rounded owner from native HTML through finished ordinary writer" {
    const a = std.testing.allocator;
    const width = 120;
    const height = 100;
    const options: layout.Options = .{
        .width = width,
        .height = height,
        .outer = 0,
        .padding = 0,
        .gap = 0,
        .cell_width = 10,
        .line_height = 18,
    };
    const prefs: Preferences = .{ .body_geometry = .standards_block_fixture };
    const fixtures = [_]struct { source: []const u8, witnessed: bool }{
        .{ .source = "<!doctype html><style>body{margin:0}main{width:80px;height:40px;border-radius:20px;background:white}</style><main></main>", .witnessed = true },
        .{ .source = "<!doctype html><style>body{margin:0}main{width:80px;height:40px;border-radius:20px;background:white;opacity:0.5}</style><main></main>", .witnessed = false },
        .{ .source = "<!doctype html><style>body{margin:0}main{width:80px;height:40px;border-radius:18px;background:white}</style><main></main>", .witnessed = false },
    };
    const page = try a.create(intake.Frame);
    defer a.destroy(page);
    for (fixtures) |fixture| {
        var normal: std.Io.Writer.Allocating = .init(a);
        defer normal.deinit();
        try snapshotWithPreferences(a, fixture.source, options, prefs, null, null, &normal.writer);
        try std.testing.expect(std.mem.indexOf(u8, normal.written(), "rounded-box") != null);
        page.* = .{};
        try intake.buildWithPreferences(a, fixture.source, options, prefs, null, null, page);
        if (page.canvas_color == null) page.canvas_color = .{ .r = 255, .g = 255, .b = 255 };
        page.fallback_text_color = cascade.systemRgb(.canvas_text, .light);
        const input = try page.owners();
        var item: ?intake.StyledBox = null;
        for (input.boxes) |box| if (box.geometry.rect.width == 80 and box.geometry.rect.height == 40) {
            try std.testing.expect(item == null);
            item = box;
        };
        const source = item orelse return error.MissingAuthoredCapsule;
        const r = source.geometry.rect;
        const x: i32 = @intCast(r.x);
        const y: i32 = @intCast(r.y);
        var probe: CapsuleReplay = .{
            .expected = .{ .node = source.source_node, .box_id = source.geometry.id },
            .query = .{ .l = x + 16, .t = y + 8, .r = x + 64, .b = y + 32 },
        };
        var queried: std.Io.Writer.Allocating = .init(a);
        defer queried.deinit();
        try paintPreparedFrameObserved(a, page, options, 1, null, null, &probe, null, null, null, &queried.writer);
        try std.testing.expectEqualSlices(u8, normal.written(), queried.written());
        std.debug.print("fixture expected={any} got={any} source={any} box={any}\n", .{ fixture.witnessed, probe.result != null, probe.expected, r });
        try std.testing.expectEqual(fixture.witnessed, probe.result != null);
        if (probe.result) |got| {
            try std.testing.expectEqual(probe.expected, got.fill.source);
            try std.testing.expectEqual(capsule_paint_owner.Rect{ .l = x, .t = y, .r = x + 80, .b = y + 40 }, got.fill.contour);
            try std.testing.expectEqual(capsule_paint_owner.Rect{ .l = 0, .t = 0, .r = width, .b = height }, got.viewport_clip);
            probe.query.r += 200;
            var over: std.Io.Writer.Allocating = .init(a);
            defer over.deinit();
            try paintPreparedFrameObserved(a, page, options, 1, null, null, &probe, null, null, null, &over.writer);
            try std.testing.expect(probe.result == null);
            try std.testing.expectEqualSlices(u8, normal.written(), over.written());
        }
    }
}

fn fixturePlacedSvgFace(_: *const anyopaque, request: intake.FontRequest) ?intake.FaceMetrics {
    if (request.font_px < 30 or request.font_px > 42 or request.weight != 500 or !std.mem.eql(u8, request.text, "Wi")) return null;
    return .{ .face_id = 37, .ascent_64 = 1536, .descent_64 = 384, .normal_line_height = 31, .advances_64 = @splat(512) };
}

test "actual parent-owned absolute SVG snaps and hard clips only its unit viewport" {
    const a = std.testing.allocator;
    const css_ctx: u8 = 0;
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .body_geometry = .standards_block_fixture,
        .text_metrics = .{ .ctx = &css_ctx, .resolve = fixturePlacedSvgFace },
    };
    const sources = [_]struct { name: []const u8, html: []const u8 }{
        .{ .name = "cross.html", .html = "<!doctype html><style>html,body{margin:0}h1{color:transparent;margin:0;font-weight:500;line-height:1.2;font-size:calc(1.375rem + 1.5vw)}#owner{position:relative;left:10px;top:12px;width:40px;height:24px}#ornament{position:absolute;display:block;right:-2px;bottom:-2px;fill:#7dd3fc}</style><h1>Wi</h1><div id=owner><svg id=ornament width=5 height=5 viewBox='0 0 5 5'><path d='M2 0h1v2h2v1h-2v2h-1v-2h-2v-1h2z'/></svg></div>\n" },
        .{ .name = "overhang.html", .html = "<!doctype html><style>html,body{margin:0}h1{color:transparent;margin:0;font-weight:500;line-height:1.2;font-size:calc(1.375rem + 1.5vw)}#owner{position:relative;left:10px;top:12px;width:40px;height:24px}#ornament{position:absolute;display:block;right:-2px;bottom:-2px;fill:#7dd3fc}</style><h1>Wi</h1><div id=owner><svg id=ornament width=5 height=5 viewBox='0 0 5 5'><path d='M-2 -2h9v9h-9z'/></svg></div>\n" },
    };
    const widths = [_]u32{ 611, 614, 615, 616, 617, 618, 619, 620, 639, 640, 641, 642 };
    for (sources) |case| {
        for (widths) |width| {
            const opt: layout.Options = .{ .width = width, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
            var receipt: Certification = .{};
            var snapshot_output: std.Io.Writer.Allocating = .init(a);
            defer snapshot_output.deinit();
            try snapshotWithPreferences(a, case.html, opt, prefs, null, &receipt, &snapshot_output.writer);
            const out = snapshot_output.written();
            const expected_y = if (width < 617) "70" else "71";
            const clip = try std.fmt.allocPrint(a, "x=\\\"47\\\" y=\\\"{s}\\\" width=\\\"5\\\" height=\\\"5\\\"", .{expected_y});
            defer a.free(clip);
            try std.testing.expect(std.mem.indexOf(u8, out, "inline-root-host-") != null);
            try std.testing.expect(std.mem.indexOf(u8, out, clip) != null);
            // This is the actual native serialized SVG snapshot; test host
            // may rasterize it independently, but never feeds oracle pixels
            // or sampled underlay back into the product.
            std.debug.print("PLACED-CLIP {s} {d} {s}\n", .{ case.name, width, out });
        }
    }
}

test "actual scope owner pairs ordinary opacity groups before writer restore" {
    const a = std.testing.allocator;
    const source = "<!doctype html><style>html,body{margin:0;background:white}section,aside,main{width:20px;height:10px}section{background:red;opacity:.5}aside{background:blue;opacity:.25}main{background:green}</style><section></section><aside></aside><main></main>\n";
    const opt: layout.Options = .{ .width = 120, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
    var normal: std.Io.Writer.Allocating = .init(a);
    defer normal.deinit();
    try snapshotWithPreferences(a, source, opt, .{ .body_geometry = .standards_block_fixture }, null, null, &normal.writer);
    const result = normal.written();
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, result, "isolated-opacity"));
    std.debug.print("OWNED-GROUP-SNAPSHOT {s}\n", .{result});

    const owner: owned_effect_stream.Owner = .{ .kind = .opacity, .slot = 0, .source_node = 2, .geometry_id = 2 };
    const wrong: owned_effect_stream.Owner = .{ .kind = .opacity, .slot = 1, .source_node = 2, .geometry_id = 2 };
    const events = [_]PaintEvent{
        .{ .before_rect = 0, .material = .{ .open_group = 0.5 }, .owner = owner },
        .{ .before_rect = 0, .material = .close_group, .owner = wrong },
    };
    var bad: std.Io.Writer.Allocating = .init(a);
    defer bad.deinit();
    try std.testing.expectError(error.UnprovedPaintScopeOwner, writeNativePaintSvg(&bad.writer, a, opt, white, &.{}, &events, null, null));
}

test "actual ordinary SVG writer binds source clip and resolved ink before blend" {
    const a = std.testing.allocator;
    const text_ctx: u8 = 0;
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .body_geometry = .standards_block_fixture,
        .text_metrics = .{ .ctx = &text_ctx, .resolve = fixturePlacedSvgFace },
    };
    const options: layout.Options = .{ .width = 640, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
    const samples = [_]struct { name: []const u8, html: []const u8, rgba: [4]u8, second_rgba: ?[4]u8 = null }{
        .{ .name = "ink20.html", .html = "<!doctype html><style>:root{--ds-gray-alpha-400:#00000014}html,body{margin:0}h1{color:transparent;margin:0;font-weight:500;line-height:1.2;font-size:calc(1.375rem + 1.5vw)}#owner{position:relative;left:10px;top:12px;width:40px;height:24px}#ornament{position:absolute;display:block;right:-2px;bottom:-2px;fill:var(--ds-gray-alpha-400)}</style><h1>Wi</h1><div id=owner><svg id=ornament width=5 height=5 viewBox='0 0 5 5'><path d='M-2 -2h9v9h-9z'/></svg></div>\n", .rgba = .{ 0, 0, 0, 20 } },
        .{ .name = "accent80.html", .html = "<!doctype html><style>:root{--ds-gray-alpha-400:#00000014}html,body{margin:0}h1{color:transparent;margin:0;font-weight:500;line-height:1.2;font-size:calc(1.375rem + 1.5vw)}#owner{position:relative;left:10px;top:12px;width:40px;height:24px}#ornament{position:absolute;display:block;right:-2px;bottom:-2px;fill:var(--ds-gray-alpha-400)}#ornament.accent{--ds-gray-alpha-400:#00800050}</style><h1>Wi</h1><div id=owner><svg id=ornament width=5 height=5 class='accent' viewBox='0 0 5 5'><path d='M-2 -2h9v9h-9z'/></svg></div>\n", .rgba = .{ 0, 128, 0, 80 } },
        .{ .name = "red-blue.html", .html = "<!doctype html><style>:root{--ds-gray-alpha-400:#00000014}html,body{margin:0}h1{color:transparent;margin:0;font-weight:500;line-height:1.2;font-size:calc(1.375rem + 1.5vw)}#owner{position:relative;left:10px;top:12px;width:40px;height:24px}#ornament{position:absolute;display:block;right:-2px;bottom:-2px;fill:var(--ds-gray-alpha-400)}</style><h1>Wi</h1><div id=owner><svg id=ornament width=5 height=5 viewBox='0 0 5 5'><path fill=\"red\" d='M-2 -2h9v9h-9z'/><path fill=\"none\" d='M0 0h5v5h-5z'/><path fill=\"blue\" d='M2 -1h5v7h-5z'/></svg></div>\n", .rgba = .{ 255, 0, 0, 255 }, .second_rgba = .{ 0, 0, 255, 255 } },
        .{ .name = "blue-red.html", .html = "<!doctype html><style>:root{--ds-gray-alpha-400:#00000014}html,body{margin:0}h1{color:transparent;margin:0;font-weight:500;line-height:1.2;font-size:calc(1.375rem + 1.5vw)}#owner{position:relative;left:10px;top:12px;width:40px;height:24px}#ornament{position:absolute;display:block;right:-2px;bottom:-2px;fill:var(--ds-gray-alpha-400)}</style><h1>Wi</h1><div id=owner><svg id=ornament width=5 height=5 viewBox='0 0 5 5'><path fill=\"blue\" d='M2 -1h5v7h-5z'/><path fill=\"none\" d='M0 0h5v5h-5z'/><path fill=\"red\" d='M-2 -2h9v9h-9z'/></svg></div>\n", .rgba = .{ 0, 0, 255, 255 }, .second_rgba = .{ 255, 0, 0, 255 } },
    };
    const page = try a.create(intake.Frame);
    defer a.destroy(page);
    for (samples) |sample| {
        var normal: std.Io.Writer.Allocating = .init(a);
        defer normal.deinit();
        var first: Certification = .{};
        try snapshotWithPreferences(a, sample.html, options, prefs, null, &first, &normal.writer);
        page.* = .{};
        var receipt: Certification = .{};
        try intake.buildWithPreferences(a, sample.html, options, prefs, null, &receipt, page);
        if (page.canvas_color == null) page.canvas_color = .{ .r = 255, .g = 255, .b = 255 };
        page.fallback_text_color = cascade.systemRgb(.canvas_text, .light);
        const slot = 2;
        const item = page.boxes[slot];
        const owner: capsule_paint_owner.Identity = .{ .node = item.source_node, .box_id = item.geometry.id };
        try std.testing.expect(page.usedPositionedSvg(slot) != null);
        var replay: SvgInkReplay = .{ .owner = owner };
        var observed: std.Io.Writer.Allocating = .init(a);
        defer observed.deinit();
        try paintPreparedFrameObserved(a, page, options, 1, null, null, null, &replay, null, null, &observed.writer);
        try std.testing.expectEqualSlices(u8, normal.written(), observed.written());
        const w = replay.result orelse return error.MissingPositionedSourceInk;
        try std.testing.expectEqual(owner, w.owner);
        try std.testing.expectEqual(@as(usize, if (sample.second_rgba != null) 2 else 1), w.layers.count);
        try std.testing.expectEqual(@as(usize, 0), w.layers.items[0].ordinal);
        if (sample.second_rgba) |second| {
            try std.testing.expectEqual(second, w.layers.items[1].rgba);
            try std.testing.expectEqual(@as(usize, 2), w.layers.items[1].ordinal);
        }
        try std.testing.expectEqual(sample.rgba, w.layers.items[0].rgba);
        try std.testing.expectEqual(svg_viewport_geometry.Rect64{ .x = 47 * 64, .y = 71 * 64, .width = 5 * 64, .height = 5 * 64 }, w.clip);
        var stale: SvgPaint = .{
            .graphic = page.svg_graphics[slot].?,
            .page = page,
            .rect = item.geometry.rect,
            .vertical = item.geometry.precise.?,
            .scroll_y = 0,
            .positioned_clip = .{ .slot = slot, .source = owner, .device = w.clip },
        };
        stale.positioned_clip.?.device.y -= 64;
        try std.testing.expectError(error.UnprovedPositionedSvgClip, positionedSvgOwner(stale, options));
        replay.owner = .{ .node = owner.node + 1, .box_id = owner.box_id };
        var wrong: std.Io.Writer.Allocating = .init(a);
        defer wrong.deinit();
        try paintPreparedFrameObserved(a, page, options, 1, null, null, null, &replay, null, null, &wrong.writer);
        try std.testing.expect(replay.result == null);
        try std.testing.expectEqualSlices(u8, normal.written(), wrong.written());
        std.debug.print("OWNED-SVG-INK {s} {s}\n", .{ sample.name, normal.written() });
    }
}

test "actual integral SVG mask writer consumes owned partial gray alpha" {
    const allocator = std.testing.allocator;
    const opts: layout.Options = .{ .width = 96, .height = 68, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .body_geometry = .standards_block_fixture,
    };
    const cases = [_]struct { name: []const u8, html: []const u8, allow: bool }{
        .{ .name = "opaque", .html = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style=\"mask-type:luminance\"><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/><rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(0 0 0)\"/><rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(128 128 128)\"/></mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=white mask=\"url(#m)\"/></svg></body></html>", .allow = true },
        .{ .name = "luminance", .html = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style=\"mask-type:luminance\"><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/><rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(0 0 0 / 0.5)\"/><rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(255 255 255 / 0.5)\"/></mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=white mask=\"url(#m)\"/></svg></body></html>", .allow = true },
        .{ .name = "alpha", .html = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:hidden;left:21px;top:13px}</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style=\"mask-type:alpha\"><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/><rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(0 0 0 / 0.5)\"/><rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(255 255 255 / 0.5)\"/></mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=white mask=\"url(#m)\"/></svg></body></html>", .allow = true },
        .{ .name = "masked-consumer", .html = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style=\"mask-type:luminance\"><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/><rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(0 0 0 / 0.5)\"/><rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(255 255 255 / 0.5)\"/></mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=\"rgb(255 255 255 / 0.5)\" mask=\"url(#m)\"/></svg></body></html>", .allow = false },
        .{ .name = "colored-source", .html = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style=\"mask-type:luminance\"><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/><rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(255 0 0 / 0.5)\"/><rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(255 255 255 / 0.5)\"/></mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=white mask=\"url(#m)\"/></svg></body></html>", .allow = false },
        .{ .name = "clip-held", .html = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:visible;left:17px;top:13px}</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style=\"mask-type:luminance\"><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/><rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(0 0 0 / 0.5)\"/><rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(255 255 255 / 0.5)\"/></mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=white mask=\"url(#m)\"/></svg></body></html>", .allow = false },
        .{ .name = "group-held", .html = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}svg{opacity:0.5}</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse style=\"mask-type:luminance\"><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/><rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(0 0 0 / 0.5)\"/><rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(255 255 255 / 0.5)\"/></mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=white mask=\"url(#m)\"/></svg></body></html>", .allow = false },
    };
    for (cases) |fixture| {
        var cert: Certification = .{};
        var test_output: std.Io.Writer.Allocating = .init(allocator);
        defer test_output.deinit();
        const result = snapshotWithPreferences(allocator, fixture.html, opts, prefs, null, &cert, &test_output.writer);
        if (!fixture.allow) {
            if (result) |_| return error.UnexpectedMaskScope else |_| {}
            try std.testing.expectEqual(@as(usize, 0), test_output.written().len);
            continue;
        }
        try result;
        try std.testing.expect(std.mem.indexOf(u8, test_output.written(), "native-integral-svg-mask") != null);
        std.debug.print("MASK-NATIVE {s} {s}\n", .{ fixture.name, test_output.written() });
    }
}

test "actual integral SVG mask writer resolves the author cascade on its resource" {
    const allocator = std.testing.allocator;
    const opts: layout.Options = .{ .width = 96, .height = 68, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: Preferences = .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .body_geometry = .standards_block_fixture,
    };
    const html_start = "<!doctype html><html><head><style>body{margin:0;background:rgb(19 113 236)}svg{width:24px;height:24px;position:absolute;overflow:hidden;left:17px;top:13px}";
    const mask_open = "</style></head><body><svg viewBox=\"0 0 24 24\"><defs><mask id=m x=\"-1\" y=\"-1\" width=\"23\" height=\"24\" maskUnits=userSpaceOnUse maskContentUnits=userSpaceOnUse ";
    const artwork =
        "><rect x=\"0\" y=\"2\" width=\"21\" height=\"16\" fill=\"rgb(255 255 255)\"/>" ++
        "<rect x=\"8\" y=\"6\" width=\"12\" height=\"14\" fill=\"rgb(0 0 0 / 0.5)\"/>" ++
        "<rect x=\"10\" y=\"3\" width=\"8\" height=\"7\" fill=\"rgb(255 255 255 / 0.5)\"/>" ++
        "</mask></defs><rect x=\"2\" y=\"0\" width=\"22\" height=\"24\" fill=white mask=\"url(#m)\"/></svg>";
    const cases = .{
        .{ "default", "", "", "", true },
        .{ "attribute", "", "mask-type=\"alpha\"", "", true },
        .{ "author-over-attribute", "mask{mask-type:luminance}", "mask-type=\"alpha\"", "", true },
        .{ "selector-specificity", "#m{mask-type:alpha}mask{mask-type:luminance}", "", "", true },
        .{ "selector-source-order", "mask{mask-type:alpha}mask{mask-type:luminance}", "", "", true },
        .{ "inline-over-author", "#m{mask-type:luminance}", "style=\"mask-type: ALPHA\"", "", true },
        .{ "author-important", "#m{mask-type:luminance!important}", "style=\"mask-type:alpha\"", "", true },
        .{ "inline-important", "#m{mask-type:luminance!important}", "style=\"mask-type:alpha!important\"", "", true },
        .{ "inline-important-source-order", "", "style=\"mask-type:alpha;mask-type:luminance!important;mask-type:alpha\"", "", true },
        .{ "noninherited", "defs{mask-type:alpha}rect{mask-type:alpha}", "", "", true },
        .{ "inherited", "defs{mask-type:alpha}mask{mask-type:inherit}", "", "", true },
        .{ "inherit-initial", "mask{mask-type:inherit}", "mask-type=\"alpha\"", "", true },
        .{ "reset-unset", "defs{mask-type:alpha}mask{mask-type:unset}", "mask-type=\"alpha\"", "", true },
        .{ "reset-initial", "mask{mask-type:initial}", "mask-type=\"alpha\"", "", true },
        .{ "layer-normal", "@layer a,b;@layer b{mask{mask-type:alpha}}@layer a{#m{mask-type:luminance}}", "", "", true },
        .{ "layer-important", "@layer a,b;@layer a{mask{mask-type:alpha!important}}@layer b{#m{mask-type:luminance!important}}", "", "", true },
        .{ "unsupported-var", "mask{mask-type:var(--paint)}", "", "", false },
        .{ "unsupported-revert", "mask{mask-type:revert}", "", "", false },
        .{ "unsupported-all", "mask{mask-type:alpha;all:inherit}", "", "", false },
        .{ "unsupported-internal-alias", "mask{svg-mask-type:alpha}", "", "", false },
        .{ "unsupported-extra-topology", "mask{mask-type:alpha}", "", "<div>Live</div>", false },
        .{ "unsupported-resource-opacity", "mask{mask-type:alpha;opacity:.5}", "", "", false },
        .{ "unsupported-rendering", "mask{mask-type:alpha}", "", "<script>document.body.textContent=\"\"</script>", false },
    };
    inline for (cases) |case| {
        const name, const css, const attributes, const extra, const expect_frame = case;
        const html = html_start ++ css ++ mask_open ++ attributes ++ artwork ++ extra ++ "</body></html>";
        var cert: Certification = .{};
        var output: std.Io.Writer.Allocating = .init(allocator);
        defer output.deinit();
        const native = snapshotWithPreferences(allocator, html, opts, prefs, null, &cert, &output.writer);
        if (expect_frame) {
            try native;
            try std.testing.expect(std.mem.indexOf(u8, output.written(), "native-integral-svg-mask") != null);
            std.debug.print("MASK-NATIVE {s} {s}\n", .{ name, output.written() });
        } else {
            if (native) |_| return error.UnexpectedMaskScope else |_| {}
            try std.testing.expectEqual(@as(usize, 0), output.written().len);
        }
    }
}

test "document aperture keeps ordinary serialized action keys and hit owners bound to source slots" {
    const a = std.testing.allocator;
    const options: layout.Options = .{ .width = 224, .height = 180 };
    const page = try a.create(intake.Frame);
    defer a.destroy(page);
    const clean = struct {
        const value: intake.Frame = .{};
    };
    @memcpy(std.mem.asBytes(page), std.mem.asBytes(&clean.value));
    try intake.build(a, "<button>First</button><button disabled>Inert</button><button>Last</button>", options, page);
    try std.testing.expectEqual(@as(usize, 3), page.result.boxes_written);
    // Different native layers change painter order, not Frame's hit order
    // or the original source IDs used by revision-scoped action identity.
    page.boxes[0].paint_order = 5;
    page.boxes[1].paint_order = 0;
    page.boxes[2].paint_order = 0;
    const IDs = struct {
        first: u32,
        last: u32,
        fn lookup(raw: *const anyopaque, source: u32) ?[]const u8 {
            const ids: *const @This() = @ptrCast(@alignCast(raw));
            return if (source == ids.first) "first-owner" else if (source == ids.last) "last-owner" else null;
        }
    };
    const Child = struct { id: u32, key: []const u8, name: []const u8, rect: layout.Rect };
    const Snapshot = struct { actions: []Child, svg: []const u8 };
    const document = try page.owners();
    const first = try document.key(0);
    const last = try document.key(2);
    const ids: IDs = .{ .first = first.source_node, .last = last.source_node };
    var frame_out: std.Io.Writer.Allocating = .init(a);
    defer frame_out.deinit();
    try paintFrame(a, page, options, 41, .{ .state = &ids, .lookup = IDs.lookup }, &frame_out.writer);
    const decoded = try std.json.parseFromSlice(Snapshot, a, frame_out.written(), .{ .ignore_unknown_fields = true });
    defer decoded.deinit();
    try std.testing.expectEqual(@as(usize, 2), decoded.value.actions.len);
    try std.testing.expect(decoded.value.svg.len > 0);
    const actions = decoded.value.actions;
    try std.testing.expectEqual(last.geometry_id, actions[0].id);
    try std.testing.expectEqual(first.geometry_id, actions[1].id);
    try std.testing.expectEqualStrings("last-owner", actions[0].key);
    try std.testing.expectEqualStrings("first-owner", actions[1].key);
    for (actions) |action| try std.testing.expectEqual(@as(?u32, action.id), page.hit(action.rect.x, action.rect.y));
}

test "buffered native metadata keeps the existing raw HTML action names and source hits" {
    const a = std.testing.allocator;
    const options: layout.Options = .{ .width = 224, .height = 180 };
    const aperture: buffered_frame_owners.Aperture = .{ .width = 224, .height = 180, .scroll_y = 0 };
    const html = "<button>First</button><button disabled>Inert</button><button>Last</button>";
    const cap: BufferedFrameLimits = .{ .owners = 4, .lines = 12, .text_bytes = 256, .actions = 2, .total_bytes = 64 * 1024, .work = 64 * 1024 };
    var retained = try prepareBufferedOrdinarySnapshot(a, html, options, 72, null, cap);
    defer retained.deinit(a);
    const view = try retained.presentation(aperture, 72);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 2 }, view.paintOrder());
    const first = view.actionAt(0) orelse return error.MissingNativeOwnerAction;
    const last = view.actionAt(2) orelse return error.MissingNativeOwnerAction;
    try std.testing.expect(view.actionAt(1) == null);
    try std.testing.expectEqualStrings("First", first.name);
    try std.testing.expectEqualStrings("Last", last.name);
    try std.testing.expectEqualStrings("First", try view.label(first.key));
    try std.testing.expectEqual(@as(usize, 1), (try view.lineRange(first.key)).len);
    for ([_]buffered_frame_owners.Action{ first, last }) |action| {
        try std.testing.expectEqual(@as(u32, 72), action.generation);
        try std.testing.expectEqual(@as(?buffered_frame_owners.Key, action.key), view.hit(action.rect.x, action.rect.y));
    }
    try std.testing.expectError(error.UnprovedBufferedAperture, retained.presentation(aperture, 71));
    var changed = aperture;
    changed.scroll_y = 1;
    try std.testing.expectError(error.UnprovedBufferedAperture, retained.presentation(changed, 72));
    var insufficient = cap;
    insufficient.actions = 1;
    try std.testing.expectError(error.BufferedFrameCapacity, prepareBufferedOrdinarySnapshot(a, html, options, 72, null, insufficient));
}

test "independent SVG shape used coverage writes proven rect and rejects active unproved coverage" {
    const a = std.testing.allocator;
    const page = try a.create(intake.Frame);
    defer a.destroy(page);
    page.requires_native_svg_coverage = true;
    const path = "M2.25 3.125h8.375v7.5h-8.375z";
    @memcpy(page.svg_bytes[0..path.len], path);
    page.svg_bytes_used = path.len;
    page.svg_path_count = 1;
    page.svg_paths[0] = .{ .shape_hint = .crisp_edges, .slice = .{ .start = 0, .len = path.len }, .fill = .{ .r = 0, .g = 0, .b = 0, .a = 255 }, .rule = .nonzero };
    const graphic: intake.SvgGraphic = .{ .start = 0, .count = 1, .view_box = .{ .x = 0, .y = 0, .width = 18, .height = 18 } };
    const rect: layout.Rect = .{ .x = 0, .y = 0, .width = 18, .height = 18 };
    const source: SvgPaint = .{ .graphic = graphic, .page = page, .rect = rect, .vertical = layout.VerticalGeometry.fromRect(rect), .scroll_y = 0 };
    const proven: CrispSourceSvg = .{ .svg = source, .x = 0, .y = 0, .w = 18 * 64, .h = 18 * 64 };
    var good: std.Io.Writer.Allocating = .init(a);
    defer good.deinit();
    try writeSourceSvgTape(&good.writer, page, graphic, false, null, proven);
    try std.testing.expect(std.mem.indexOf(u8, good.written(), "data-kind=\"native-crisp-svg-rect\" x=\"2\" y=\"3\" width=\"9\" height=\"8\"") != null);

    var wrong: std.Io.Writer.Allocating = .init(a);
    defer wrong.deinit();
    var non_unit = proven;
    non_unit.w = 19 * 64;
    try std.testing.expectError(error.UnsupportedUsedSvgShapeRendering, writeSourceSvgTape(&wrong.writer, page, graphic, false, null, non_unit));
    try std.testing.expectError(error.UnsupportedUsedSvgShapeRendering, writeSourceSvgTape(&wrong.writer, page, graphic, false, null, null));
    var rounded = proven;
    rounded.svg.graphic.rounded_clip_owner = 0;
    try std.testing.expectError(error.UnsupportedUsedSvgShapeRendering, writeSourceSvgTape(&wrong.writer, page, rounded.svg.graphic, false, null, rounded));
    page.svg_paths[0].shape_hint = .optimize_speed;
    const triangle = "M2.25 3.125 L10.625 6.5 L5.125 11.25Z";
    @memcpy(page.svg_bytes[0..triangle.len], triangle);
    page.svg_paths[0].slice.len = triangle.len;
    try std.testing.expectError(error.UnsupportedUsedSvgShapeRendering, writeSourceSvgTape(&wrong.writer, page, graphic, false, null, proven));
    try std.testing.expectEqual(@as(usize, 0), wrong.written().len);

    page.svg_paths[0].shape_hint = .geometric_precision;
    var right: std.Io.Writer.Allocating = .init(a);
    defer right.deinit();
    try writeSourceSvgTape(&right.writer, page, graphic, false, null, proven);
    try std.testing.expect(std.mem.indexOf(u8, right.written(), "shape-rendering=\"geometricPrecision\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, right.written(), triangle) != null);
}

test "one document owner account crosses the complete ordinary source layout and real writer unchanged" {
    const a = std.testing.allocator;
    const source = "<button>First</button><button disabled>Inert</button><button>Last</button>";
    const opts: layout.Options = .{ .width = 224, .height = 180 };
    const prefs: Preferences = .{};
    const E = DocumentOwnerExecution.Execution;
    const cap: DocumentOwnerExecution.Budget = .{ .bytes = 32 * 1024 * 1024, .work = 2_000_000 };
    var capture: E = .init(a, 151, cap);
    var native: std.Io.Writer.Allocating = .init(a);
    defer native.deinit();
    var legacy: std.Io.Writer.Allocating = .init(a);
    defer legacy.deinit();
    try snapshotWithPreferences(a, source, opts, prefs, null, null, &legacy.writer);
    const proof = try snapshotWithDocumentOwnerExecution(a, source, opts, prefs, null, null, null, &capture, &native.writer);
    try std.testing.expectEqualStrings(legacy.written(), native.written());
    try std.testing.expectEqual(@as(usize, 3), proof.owners);
    try std.testing.expectEqual(@as(usize, 6), proof.sources);
    try std.testing.expectEqual(@as(u64, 151), proof.generation);
    try std.testing.expectEqual(@as(usize, 0), capture.account.live_bytes);
    try std.testing.expectEqual(DocumentOwnerExecution.Phase.consumed, capture.phase);
    const Snapshot = struct { actions: []struct { id: u32, name: []const u8 } };
    const parsed = try std.json.parseFromSlice(Snapshot, a, native.written(), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 2), parsed.value.actions.len);
    try std.testing.expectEqualStrings("First", parsed.value.actions[0].name);
    try std.testing.expectEqualStrings("Last", parsed.value.actions[1].name);
    try std.testing.expect(parsed.value.actions[0].id != parsed.value.actions[1].id);

    var held_output: std.Io.Writer.Allocating = .init(a);
    defer held_output.deinit();
    try std.testing.expectError(DocumentOwnerExecution.held, snapshotWithDocumentOwnerExecution(a, source, opts, prefs, null, null, null, &capture, &held_output.writer));
    var small: E = .init(a, 152, .{ .bytes = 127, .work = cap.work });
    try std.testing.expectError(error.DocumentOwnerLeaseBudget, snapshotWithDocumentOwnerExecution(a, source, opts, prefs, null, null, null, &small, &held_output.writer));
    try std.testing.expect(proof.charged_work > 0);
    var late: E = .init(a, 153, .{ .bytes = cap.bytes, .work = proof.charged_work - 1 });
    try std.testing.expectError(error.DocumentOwnerLeaseBudget, snapshotWithDocumentOwnerExecution(a, source, opts, prefs, null, null, null, &late, &held_output.writer));
    try std.testing.expectEqual(@as(usize, 0), held_output.written().len);
    try std.testing.expectEqual(@as(usize, 0), small.account.live_bytes);
    try std.testing.expectEqual(@as(usize, 0), late.account.live_bytes);
    try std.testing.expectEqual(DocumentOwnerExecution.Phase.failed, late.phase);
    try std.testing.expect(late.account.high_bytes > small.account.high_bytes);
}

test "owned wide PRE band writes actual ordered device fill and rail and rejects unproved substrate" {
    const a = std.testing.allocator;
    const bg = cascade.ColorCSSOM.resolveWideInk("oklab(.55 -.1 .04 / .15)", .{}).?;
    const rail = cascade.ColorCSSOM.resolveWideInk("lab(61 20 -36)", .{}).?;
    const source: intake.OwnedWidePreBand.Source = .{
        .slot = 7,
        .node = 22,
        .port_slot = 4,
        .port_node = 18,
        .rank = 22,
        .edge_width_px = 2,
        .background = bg,
        .rail = rail,
    };
    const options: layout.Options = .{ .width = 100, .height = 80 };
    const port: intake.OwnedWidePreBand.Rect64 = .{ .x = 6 * 64 + 13, .y = 8 * 64, .width = 83 * 64 - 13, .height = 62 * 64 };
    const row: intake.OwnedWidePreBand.Rect64 = .{ .x = port.x, .y = 28 * 64, .width = port.width + 12 * 64, .height = 16 * 64 };
    const phys = try intake.OwnedWidePreBand.place(&source, row, port, .{ .x = 6, .y = 8, .width = 83, .height = 62 }, 8, options);
    const entries = [_]PaintEvent{.{ .before_rect = 0, .material = .{ .wide_pre_band = .{ .own = &source, .device = phys } } }};
    var first: std.Io.Writer.Allocating = .init(a);
    defer first.deinit();
    try writeNativePaintSvg(&first.writer, a, options, .{ 1, 1, 1, 1 }, &.{}, &entries, null, null);
    const colors = try phys.settle(.{ 255, 255, 255 });
    const interior = try std.fmt.allocPrint(a, "data-kind=\"owned-pre-highlight\" x=\"8\" y=\"28\" width=\"81\" height=\"16\" fill=\"#{s}\"", .{std.fmt.bytesToHex(colors[0], .lower)});
    defer a.free(interior);
    const edge = try std.fmt.allocPrint(a, "data-kind=\"owned-pre-highlight-rail\" x=\"6\" y=\"28\" width=\"2\" height=\"16\" fill=\"#{s}\"", .{std.fmt.bytesToHex(colors[1], .lower)});
    defer a.free(edge);
    const image = first.written();
    const fill_at = std.mem.indexOf(u8, image, interior) orelse return error.ExpectedHighlight;
    const edge_at = std.mem.indexOf(u8, image, edge) orelse return error.ExpectedHighlight;
    try std.testing.expect(fill_at < edge_at);

    // The ordinary product buffers output privately until the complete
    // native writer succeeds, so no guessed alpha can escape from here.
    var unknown: std.Io.Writer.Allocating = .init(a);
    defer unknown.deinit();
    try std.testing.expectError(error.UnprovedWideStrokeBackdrop, writeNativePaintSvg(&unknown.writer, a, options, .{ 1, 1, 1, 0.5 }, &.{}, &entries, null, null));

    const owner: owned_effect_stream.Owner = .{ .kind = .opacity, .slot = 0, .source_node = 1, .geometry_id = 1 };
    const grouped = [_]PaintEvent{
        .{ .before_rect = 0, .material = .{ .open_group = 0.5 }, .owner = owner },
        entries[0],
        .{ .before_rect = 0, .material = .close_group, .owner = owner },
    };
    try std.testing.expectError(error.UnprovedWidePreBand, writeNativePaintSvg(&unknown.writer, a, options, .{ 1, 1, 1, 1 }, &.{}, &grouped, null, null));
}
