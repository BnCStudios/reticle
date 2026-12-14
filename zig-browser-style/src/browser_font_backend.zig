//! Explicit host-owned faces for the native page compositor. No ambient
//! discovery, web font loading, fallback-to-a-lookalike, or hinting.
const std = @import("std");
const font_contract = @import("browser_font_contract");
const metrics = @import("sfnt_metrics.zig");
const latin = font_contract.LatinRuns;
const weight_match = @import("font_weight_match.zig");
const outline = @import("sfnt_outline.zig");
const capture = @import("capture_font_registry.zig");
const stock_fallback = @import("stock_font_fallback.zig");
const ascii_identity = @import("sfnt_ascii_identity.zig");
const ascii_run = @import("ascii_advance_run.zig");
const pair_position = @import("sfnt_pair_position.zig");
const passive_serif = @import("passive_default_serif.zig");
const ordinary_serif = @import("ordinary_stock_serif.zig");
pub const CapturedFonts = struct {
    pub const max_faces = capture.max_faces;
    pub const max_compressed = capture.max_compressed;
    pub const max_sfnt = capture.max_sfnt;
    pub const Pin = capture.Pin;
    pub const Captured = capture.Captured;
    pub const Style = capture.Style;
    const unavailable_aliases = [_][]const u8{ "headline-fallback", "text-fallback" };
    const absence_oracle_sha = "622a3a201e5fb9d3e2863e9968bcda82c4665315b68650358e3925c9ef0bc117";
    const first_id: u32 = 6;

    const Rule = struct { bytes: [384]u8 = undefined, len: u16 = 0 };
    registry: capture.Registry,
    rules: [max_faces]Rule = @splat(.{}),
    active: [max_faces]bool = @splat(false),
    calibrated_zero: [max_faces]bool = @splat(false),
    calibrated_integral_baseline: [max_faces]bool = @splat(false),
    inline_band_strut: [max_faces]bool = @splat(false),
    inline_band_ink: [max_faces]bool = @splat(false),
    body_bolder_ink: [max_faces]bool = @splat(false),
    unavailable_active: [unavailable_aliases.len]bool = @splat(false),
    prove_helvetica_absent: bool = false,

    pub fn init(allocator: std.mem.Allocator) CapturedFonts {
        return .{ .registry = capture.Registry.init(allocator) };
    }

    pub fn deinit(self: *CapturedFonts) void {
        self.registry.deinit();
    }

    pub fn pin(self: *CapturedFonts, family: []const u8, weight: u16, style: Style, resource: Pin, source: Captured) !void {
        for (unavailable_aliases) |alias| if (std.ascii.eqlIgnoreCase(family, alias)) return error.InvalidCaptureFontFamily;
        if (self.registry.len == max_faces) return error.FaceLimit;
        var rule: Rule = .{};
        const descriptor = try std.fmt.bufPrint(&rule.bytes, "font-display:swap;font-family:{s};font-style:{s};font-weight:{d};src:url(\"{s}\") format(\"woff2\")", .{ family, @tagName(style), weight, resource.path });
        rule.len = @intCast(descriptor.len);
        const id = try self.registry.register(.{
            .family = family,
            .weight = weight,
            .style = style,
            // This exact descriptor enrolls only when author CSS omits
            // unicode-range (its initial all-scalar range). Actual cmap
            // coverage and the bounded shaping repertoire both apply when
            // consuming a scalar. No non-ASCII fallback is inferred.
            .ranges = &.{
                .{ .first = 0, .last = 0xd7ff },
                .{ .first = 0xe000, .last = 0x10ffff },
            },
        }, resource, source);
        self.rules[@backingInt(id)] = rule;
        const hashed = std.fmt.bytesToHex(resource.sfnt_sha256, .lower);
        // Blink origin calibration studied independently on the exact
        // prepared Mozilla Text semibold face carrying this wire pin.
        self.calibrated_integral_baseline[@backingInt(id)] =
            std.mem.eql(u8, &hashed, "b00bebab1bbda6c19a982b6bbda267b213bdefdadf363a514a810449d6b7a68c") and
            std.mem.eql(u8, &std.fmt.bytesToHex(resource.woff2_sha256, .lower), "9d3f980121659e323f3a19a62eb3821864664b33064d5e75ac457ad9b5e29955");
        const wire_hashed = std.fmt.bytesToHex(resource.woff2_sha256, .lower);
        // Separate roles and exact wire+prepared identities: this does not
        // broaden the earlier ordinary-run integral-baseline profile.
        self.inline_band_strut[@backingInt(id)] =
            std.mem.eql(u8, &hashed, "79b804f3c77385c19e293890a58edb5f5f67d21bf1d470f942ce488d2f806e0f") and
            std.mem.eql(u8, &wire_hashed, "1153e6a3191bb14dd40cf167d93ab5da23799309cb096c705f3fe6e06fb8d2af");
        self.inline_band_ink[@backingInt(id)] =
            std.mem.eql(u8, &hashed, "2ae85fab1ac83cdc5387845335e10f88f89c02180b8a0196f253ff2fc8364e48") and
            std.mem.eql(u8, &wire_hashed, "435b82048776b334bfb6768a3909aee9147d13bb43d7526fd4923ae110da80a1");
        self.body_bolder_ink[@backingInt(id)] =
            std.mem.eql(u8, &hashed, "20b32c8e6a6698fa29de0e8d924bf514b6a4a06576085d04264b876e3745e7fa") and
            std.mem.eql(u8, &wire_hashed, "d3f1e13f9d0567c4aeaef24d0945bc7d6884b7a0b37228dfccb58f2c846f9afb");
        // Grid-fit calibration belongs to the prepared bytes, not the
        // family label, URL, or arbitrary font registered under that name.
        self.calibrated_zero[@backingInt(id)] = for ([_][]const u8{
            "79b804f3c77385c19e293890a58edb5f5f67d21bf1d470f942ce488d2f806e0f",
            "b00bebab1bbda6c19a982b6bbda267b213bdefdadf363a514a810449d6b7a68c",
        }) |pin_value| {
            if (std.mem.eql(u8, &hashed, pin_value)) break true;
        } else false;
    }

    /// This is not ambient local-font discovery. The caller opts into the
    /// named archived Linux Chromium reference only, with its independently
    /// measured unavailable result. No other OS, local source or variant
    /// can reuse this reference-specific proof.
    pub fn approveLocalAbsence(self: *CapturedFonts, origin: []const u8, family: []const u8, oracle_sha: []const u8) !void {
        if (!std.mem.eql(u8, origin, "https://www.mozilla.org") or
            !std.mem.eql(u8, family, "Helvetica Neue") or
            !std.mem.eql(u8, oracle_sha, absence_oracle_sha))
            return error.UnprovedCaptureLocalFontAvailability;
        self.prove_helvetica_absent = true;
    }

    pub fn unavailableCount(self: *const CapturedFonts) usize {
        var count: usize = 0;
        for (self.unavailable_active) |hit| count += @intFromBool(hit);
        return count;
    }

    pub fn activeCount(self: *const CapturedFonts) usize {
        var count: usize = 0;
        for (self.active[0..self.registry.len]) |used| count += @intFromBool(used);
        return count;
    }

    pub fn sink(self: *CapturedFonts) font_contract.CaptureFaceSink {
        @memset(&self.active, false);
        @memset(&self.unavailable_active, false);
        return .{ .ctx = self, .enroll = enroll };
    }

    fn enroll(ctx: *anyopaque, rule: []const u8) bool {
        const self: *CapturedFonts = @ptrCast(@alignCast(ctx));
        if (self.prove_helvetica_absent) {
            inline for (unavailable_aliases, 0..) |alias, i| {
                const descriptor = "ascent-override:84%;descent-override:36%;font-family:" ++ alias ++ ";line-gap-override:0%;size-adjust:98%;src:local(\"Helvetica Neue\")";
                if (std.mem.eql(u8, std.mem.trim(u8, rule, " \r\n\t"), descriptor)) {
                    if (self.unavailable_active[i]) return false;
                    self.unavailable_active[i] = true;
                    return true;
                }
            }
        }
        for (self.rules[0..self.registry.len], 0..) |wanted, i| {
            if (std.mem.eql(u8, std.mem.trim(u8, rule, " \r\n\t"), wanted.bytes[0..wanted.len])) {
                if (self.active[i]) return false;
                self.active[i] = true;
                return true;
            }
        }
        return false;
    }

    fn select(self: *const CapturedFonts, req: font_contract.FontRequest) ?u32 {
        // The legacy ASCII call keeps exactly its prior scope.
        if (req.text.len != 1 or req.text[0] <= ' ' or req.text[0] > '~') return null;
        return self.selectScalar(req, req.text[0]);
    }

    fn selectScalar(self: *const CapturedFonts, req: font_contract.FontRequest, cp: u21) ?u32 {
        if (req.synthesis != null) return null; // This roster's style matching is not proved.
        if (req.weight < 1 or req.weight > 1000) return null;
        const stack = req.family orelse return null;
        const family = family: {
            var i: usize = 0;
            while (stack.at(i)) |member| : (i += 1) {
                const wanted = switch (member) {
                    .name => |name| name,
                    else => return null,
                };
                var unavailable = false;
                for (unavailable_aliases, 0..) |alias, j| {
                    if (self.unavailable_active[j] and std.ascii.eqlIgnoreCase(wanted, alias)) {
                        unavailable = true;
                        break;
                    }
                }
                if (!unavailable) break :family wanted;
            }
            return null;
        };
        const id = self.registry.resolveActive(family, .normal, req.weight, cp, &self.active) orelse return null;
        if (req.weight >= 600 and (self.registry.weightAt(id) orelse return null) < 600) return null;
        const raw = @backingInt(id);
        return if (self.active[raw]) first_id + raw else null;
    }

    fn nativeFace(self: *const CapturedFonts, id: u32) ?*const capture.StaticFace {
        if (id < first_id or id >= first_id + max_faces) return null;
        const raw: u8 = @intCast(id - first_id);
        if (!self.active[raw]) return null;
        return self.registry.faceAt(@fromBackingInt(raw));
    }
};

pub const Segment = outline.Segment;
pub const Point = outline.Point;
const Sha256 = std.crypto.hash.sha2.Sha256;
const regular_sha = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d";
const bold_sha = "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5";
const ahem_sha = "b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448";

pub const ahem_face_id: u32 = 3;
pub const punctuation_math_id: u32 = 4;
pub const punctuation_symbols_id: u32 = 5;
const first_stock_face_id: u32 = CapturedFonts.first_id + CapturedFonts.max_faces;
const last_stock_face_id: u32 = first_stock_face_id + 3;
const passive_serif_face_id: u32 = last_stock_face_id + 1;
pub const max_face_id: u32 = passive_serif_face_id;
pub const PassiveDefaultSerif = passive_serif.Lease;

pub fn preparePassiveDefaultSerif(bytes: []const u8) !PassiveDefaultSerif {
    return .{ .face = try parseFace(bytes, passive_serif.pin), .bytes = bytes };
}
const punctuation_symbols_sha = "876598db5f1e3bef2bc77c4d94c5b0d5d2c1620be4878a06f18fb5434e331688";

const RegisteredPunctuation = struct {
    face: Face,
    id: u32,

    fn parse(bytes: []const u8) !RegisteredPunctuation {
        // Recognize exactly two authorized font byte identities, never an ambient fallback.
        if (parseFace(bytes, punctuation_math_sha)) |face| {
            return .{ .face = face, .id = punctuation_math_id };
        } else |err| {
            if (err != error.TrustedFontIdentityMismatch) return err;
        }
        return .{ .face = try parseFace(bytes, punctuation_symbols_sha), .id = punctuation_symbols_id };
    }

    fn supports(self: RegisteredPunctuation, cp: u21) bool {
        // Symbols 2 has only mark/mkmk GPOS and ccmp ligatures. Admit
        // this audited odd-scalar bracket family, with no applicable
        // lookup for a lone glyph in an isolated default LTR face run.
        return self.id == punctuation_math_id or (cp >= 0x2769 and cp <= 0x2775 and cp & 1 == 1);
    }
};
const punctuation_math_sha = "8242bd1e55368b27e32455260754cf9aa58f3ad7ea80664b66c21f1b09910d6c";

pub const Face = capture.StaticFace;

fn parseFace(bytes: []const u8, expected: []const u8) !Face {
    var raw: [32]u8 = undefined;
    Sha256.hash(bytes, &raw, .{});
    const digest = std.fmt.bytesToHex(raw, .lower);
    if (!std.mem.eql(u8, &digest, expected)) return error.TrustedFontIdentityMismatch;
    const font = try metrics.Font.parse(bytes);
    if (font.ascent <= 0 or font.descent > 0 or font.line_gap < 0)
        return error.UnsupportedFaceMetrics;
    return .{ .metrics = font, .outlines = try outline.OutlineFont.parse(bytes) };
}

pub const max_latin_clusters = 256;
pub const LatinPlacement = struct {
    byte_start: usize,
    byte_end: usize,
    scalar: u21,
    glyph_id: u16,
    /// Natural hmtx origins/advances before CSS size scaling.
    pen_x: u32,
    advance: u16,
    /// Cumulative origin scaled to 1/64 CSS px; rounding does not drift.
    x_64: u32,
    advance_64: u32,
    has_ink: bool,
};
pub const LatinRun = struct {
    face_id: u32,
    units_per_em: u16,
    ascent_64: u32,
    descent_64: u32,
    normal_line_height: u32,
    total_advance_64: u32,
    placements: []const LatinPlacement,
};
pub const LatinResolution = union(enum) {
    run: LatinRun,
    rejected: latin.Rejection,
    unsupported_face,
    unsupported_punctuation_pair,
    unsupported_outline: struct { byte_start: usize, byte_end: usize, glyph_id: u16, reason: outline.OutlineError },
};

pub const StockProfile = stock_fallback.Profile;
const italic_latin = @import("stock_italic_latin.zig");
pub const StockItalicGlyph = italic_latin.Glyph;
pub const StockPreSlot = stock_fallback.Slot;
pub const StockItalicMeasurement = struct { face: font_contract.FaceMetrics, advance: u32 };
pub const StockCapture = struct {
    source: stock_fallback.ArchiveFaces = .{},
    host: stock_fallback.StockFaces,

    pub fn init(bytes: [4][]const u8) !StockCapture {
        return initFor(.tailwind, bytes);
    }
    pub fn initFor(profile: StockProfile, bytes: [4][]const u8) !StockCapture {
        return .{ .source = .{ .profile = profile }, .host = try stock_fallback.StockFaces.initFor(profile, bytes) };
    }

    fn prepare(raw: *anyopaque, html: []const u8, sheets: []const []const u8) bool {
        const self: *StockCapture = @ptrCast(@alignCast(raw));
        return self.source.prepare(html, sheets);
    }
    fn enroll(raw: *anyopaque, rule: []const u8) bool {
        const self: *StockCapture = @ptrCast(@alignCast(raw));
        return self.source.admit(rule);
    }
    fn complete(raw: *anyopaque) bool {
        const self: *StockCapture = @ptrCast(@alignCast(raw));
        return self.source.finished();
    }
    fn exactTailwindPlanSource(raw: *anyopaque) bool {
        const self: *StockCapture = @ptrCast(@alignCast(raw));
        return self.host.profile == .tailwind and self.source.profile == .tailwind and
            self.source.binding.authenticated and self.source.finished();
    }

    fn provedLiteralUprightSynthesis(raw: *anyopaque) bool {
        const self: *StockCapture = @ptrCast(@alignCast(raw));
        // The Vercel roster's existing selection returns an exact real
        // upright static face, never an inferred bold/italic/caps face.
        // The completed source binding couples both the document and
        // actual available stylesheet transcript to that measured roster.
        return self.host.profile == .vercel and self.source.profile == .vercel and
            self.source.binding.authenticated and self.source.finished();
    }

    fn sink(self: *StockCapture) font_contract.CaptureFaceSink {
        self.source = .{ .profile = self.host.profile };
        return .{
            .ctx = self,
            .prepare = prepare,
            .enroll = enroll,
            .complete = complete,
            .broad_class_inventory = self.host.profile == .vercel,
            .exact_tailwind_plan_source = if (self.host.profile == .tailwind) exactTailwindPlanSource else null,
            .proved_literal_upright_synthesis = if (self.host.profile == .vercel) provedLiteralUprightSynthesis else null,
        };
    }

    pub fn expected(self: *const StockCapture) usize {
        return self.source.expected();
    }
    pub fn enrolled(self: *const StockCapture) usize {
        return @popCount(self.source.proven);
    }
};

pub const FontSet = struct {
    regular: ?Face,
    regular_sfnt: ?[]const u8 = null,
    bold_sfnt: ?[]const u8 = null,
    captured: ?*CapturedFonts = null,
    stock: ?*StockCapture = null,
    passive_default_serif: ?*const PassiveDefaultSerif = null,
    ordinary_stock_default_serif: bool = false,
    stock_italic: ?italic_latin.Face = null,
    bold: ?Face,
    ahem: ?Face = null,
    punctuation_fallback: ?RegisteredPunctuation = null,

    pub fn init(regular: []const u8, bold: ?[]const u8) !FontSet {
        return initWithAhem(regular, bold, null);
    }

    /// All supplied byte slices are host-owned and must remain valid until
    /// the snapshot has committed. Ahem is opt-in and never a default face.
    pub fn initWithAhem(regular: []const u8, bold: ?[]const u8, ahem: ?[]const u8) !FontSet {
        return initWithFallback(regular, bold, ahem, null);
    }

    pub fn initWithFallback(regular: []const u8, bold: ?[]const u8, ahem: ?[]const u8, punctuation_fallback: ?[]const u8) !FontSet {
        return .{
            .regular = try parseFace(regular, regular_sha),
            .regular_sfnt = regular,
            .bold_sfnt = bold,
            .bold = if (bold) |b| try parseFace(b, bold_sha) else null,
            .ahem = if (ahem) |a| try parseFace(a, ahem_sha) else null,
            .punctuation_fallback = if (punctuation_fallback) |f| try RegisteredPunctuation.parse(f) else null,
        };
    }

    /// Revocable to this FontSet, used only by certified immutable stdin.
    /// Slots 1 and 2 are the actual pinned regular and bold outlines.
    pub fn initOrdinaryStockSerif(regular: []const u8, bold: []const u8) !FontSet {
        return .{
            .regular = try parseFace(regular, ordinary_serif.regular_sha),
            .bold = try parseFace(bold, ordinary_serif.bold_sha),
            .regular_sfnt = regular,
            .bold_sfnt = bold,
            .ordinary_stock_default_serif = true,
        };
    }

    pub fn withCaptured(faces: *CapturedFonts) FontSet {
        return .{ .regular = null, .bold = null, .captured = faces };
    }

    pub fn withStock(stock: *StockCapture) FontSet {
        return .{ .regular = null, .bold = null, .stock = stock };
    }

    pub fn withPassiveDefaultSerif(self: *const FontSet, held: *const PassiveDefaultSerif) !FontSet {
        if (self.regular == null or self.stock != null or self.captured != null or self.passive_default_serif != null or self.ordinary_stock_default_serif)
            return error.UncertifiedPassiveDefaultFont;
        // The lease is private to a synchronous passive frame builder.
        var copy = self.*;
        copy.passive_default_serif = held;
        return copy;
    }

    /// Host-only opt in: immutable supplied bytes, no ambient fallback.
    pub fn registerStockItalic(self: *FontSet, source: []const u8) !void {
        const stock = self.stock orelse return error.WrongReferenceFace;
        if (stock.host.profile != .tailwind) return error.WrongReferenceFace;
        self.stock_italic = try italic_latin.Face.init(source);
    }

    pub fn registerReactNotoItalic(self: *FontSet, bytes: []const u8) !void {
        const host = self.stock orelse return error.WrongReferenceFace;
        if (host.host.profile != .react) return error.WrongReferenceFace;
        self.stock_italic = try italic_latin.Face.initFor(.noto_sans, bytes);
    }

    fn measureArchiveEmphasis(raw: *const anyopaque, req: font_contract.FontRequest) ?font_contract.MeasuredArchiveProse {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const host = self.stock orelse return null;
        if (host.host.profile != .react or !host.source.finished() or !host.source.binding.authenticated or
            req.allow_ahem or req.allow_latin or req.font_px != 20 or req.weight != 400 or req.ligatures != .normal or
            !req.features.isNormal() or req.letter_spacing_px != 0 or req.measure_positioned_inline_ink or req.text.len == 0 or req.text.len > 16)
            return null;
        const family = req.family orelse return null;
        if (stock_fallback.StockFaces.selectReact(&family, 400, req.text, host.source.binding) != .inter_regular) return null;
        const face = self.stock_italic orelse return null;
        var glyphs: [16]italic_latin.Glyph = undefined;
        const width = face.position(20, 400, true, &.{}, req.text, glyphs[0..req.text.len]) catch return null;
        const native = face.metrics;
        const scale = req.font_px / @as(f64, @floatFromInt(native.units_per_em));
        const a = @as(f64, @floatFromInt(native.ascent)) * scale;
        const d = @as(f64, @floatFromInt(-@as(i32, native.descent))) * scale;
        const g = @as(f64, @floatFromInt(native.line_gap)) * scale;
        return .{ .width = width, .face = .{
            .face_id = 0,
            .ascent_64 = fixed(a),
            .descent_64 = fixed(d),
            .normal_line_height = @intFromFloat(@ceil(a + d + g)),
            .advances_64 = @splat(0),
        } };
    }

    /// The style side must prove direct UA emphasis from the same pinned
    /// render transaction. ID 0 keeps this a sizing result, not paint
    /// authorization; the emitted glyphs belong to the exact supplied face.
    pub fn measureStockItalic(self: *const FontSet, req: font_contract.FontRequest, out: []StockItalicGlyph) ?StockItalicMeasurement {
        const host = self.stock orelse return null;
        if (host.host.profile != .tailwind or !host.source.finished() or !host.source.binding.authenticated or
            req.allow_ahem or req.allow_latin or req.font_px != 14 or req.weight != 400 or req.ligatures != .normal)
            return null;
        const face = self.stock_italic orelse return null;
        const family = req.family orelse return null;
        if (stock_fallback.StockFaces.select(&family, 400, false, host.source.binding) != .inter_regular) return null;
        var enabled: [7][4]u8 = undefined;
        const width = face.position(14, 400, true, req.features.write(&enabled), req.text, out) catch return null;
        const font = face.metrics;
        const scale = req.font_px / @as(f64, @floatFromInt(font.units_per_em));
        const asc = @as(f64, @floatFromInt(font.ascent)) * scale;
        const desc = @as(f64, @floatFromInt(-@as(i32, font.descent))) * scale;
        const leading = @as(f64, @floatFromInt(font.line_gap)) * scale;
        return .{ .advance = width, .face = .{
            .face_id = 0,
            .ascent_64 = fixed(asc),
            .descent_64 = fixed(desc),
            .normal_line_height = @intFromFloat(@ceil(asc + desc + leading)),
            .advances_64 = @splat(0),
        } };
    }

    fn measureTailwindItalic(raw: *const anyopaque, req: font_contract.FontRequest) ?font_contract.MeasuredArchiveProse {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        if (req.letter_spacing_px != 0 or req.allow_punctuation_fallback or req.features.hasReference() or
            req.text.len == 0 or req.text.len > stock_fallback.limit) return null;
        var positions: [stock_fallback.limit]StockItalicGlyph = undefined;
        const shaped = self.measureStockItalic(req, positions[0..req.text.len]) orelse return null;
        return .{ .width = shaped.advance, .face = shaped.face };
    }

    fn measureTailwindPre(raw: *const anyopaque, req: font_contract.FontRequest) ?font_contract.MeasuredArchiveProse {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const host = self.stock orelse return null;
        if (host.host.profile != .tailwind or !host.source.finished() or !host.source.binding.authenticated or req.font_px != 14 or req.weight != 400 or
            req.letter_spacing_px != 0 or req.allow_latin or req.allow_ahem or req.allow_punctuation_fallback or req.features.hasReference() or
            req.ligatures != .normal or req.text.len == 0 or req.text.len > stock_fallback.limit) return null;
        const id = self.selectStockFace(req) orelse return null;
        if (id != .mono_regular) return null;
        var positions: [stock_fallback.limit]StockPreSlot = undefined;
        var tags: [7][4]u8 = undefined;
        const advance = host.host.positionMonoPre(id, 14, req.text, req.features.write(&tags), positions[0..req.text.len]) catch return null;
        var face = self.stockFaceMetrics(id, req.font_px) orelse return null;
        face.face_id = 0;
        return .{ .width = advance, .face = face };
    }

    pub fn captureSink(self: *const FontSet) ?font_contract.CaptureFaceSink {
        return if (self.captured) |faces| faces.sink() else if (self.stock) |host| host.sink() else null;
    }

    pub fn faceAt(self: *const FontSet, id: u32) ?*const Face {
        if (self.stock) |host| {
            if (!host.source.finished() or id < first_stock_face_id or id > last_stock_face_id) return null;
            return &host.host.face(@fromBackingInt(@intCast(id - first_stock_face_id))).view;
        }
        if (self.captured) |faces| return faces.nativeFace(id);
        if (id == passive_serif_face_id) return if (self.passive_default_serif) |lease| &lease.face else null;
        return switch (id) {
            1 => if (self.regular) |*regular| regular else null,
            2 => if (self.bold) |*b| b else null,
            ahem_face_id => if (self.ahem) |*a| a else null,
            punctuation_math_id, punctuation_symbols_id => if (self.punctuation_fallback) |*f| (if (f.id == id) &f.face else null) else null,
            else => null,
        };
    }

    /// Strict direct-mapped adapter. Only the explicit Latin request uses
    /// non-ASCII placements in the trusted page provider.
    /// Text is validated before touching caller output; no shaping, kerning,
    /// font substitution, synthesis, normalization, or fallback to .notdef.
    pub fn resolveLatinRun(self: *const FontSet, req: font_contract.FontRequest, out: []LatinPlacement) LatinResolution {
        if (req.features.hasReference()) return .unsupported_face;
        if (!std.math.isFinite(req.font_px) or req.font_px < 8 or req.font_px > 96)
            return .unsupported_face;
        if (self.captured != null) return .unsupported_face;
        const id = registeredFace(req, self.bold != null, self.ahem != null) orelse return .unsupported_face;
        const face = self.faceAt(id) orelse unreachable;
        var raw: [max_latin_clusters]latin.Cluster = undefined;
        const clusters = switch (latin.inspectWithPunctuation(req.text, face.metrics, &raw, req.punctuation)) {
            .rejected => |reject| return .{ .rejected = reject },
            .run => |run| run,
        };
        if (req.punctuation) |admit| {
            if (clusters.clusters.len > 1) for (clusters.clusters[0 .. clusters.clusters.len - 1], clusters.clusters[1..]) |left, right| {
                if (admit(left.scalar) or admit(right.scalar)) {
                    if (@import("kern_guard.zig").rejects(id, left.glyph, right.glyph)) return .unsupported_punctuation_pair;
                }
            };
        }
        if (clusters.clusters.len > out.len) return .{ .rejected = .{
            .reason = .output_capacity,
            .byte_start = 0,
            .byte_end = req.text.len,
        } };
        var ink: [max_latin_clusters]bool = undefined;
        var scratch: [4096]Segment = undefined;
        for (clusters.clusters, 0..) |cluster, i| {
            const segments = face.outlines.glyphSegments(cluster.glyph, &scratch) catch |err|
                return .{ .unsupported_outline = .{
                    .byte_start = cluster.byte_start,
                    .byte_end = cluster.byte_end,
                    .glyph_id = cluster.glyph,
                    .reason = err,
                } };
            ink[i] = segments.len != 0;
        }
        const scale = req.font_px / @as(f64, @floatFromInt(face.metrics.units_per_em));
        const asc = @as(f64, @floatFromInt(face.metrics.ascent)) * scale;
        const desc = @as(f64, @floatFromInt(-@as(i32, face.metrics.descent))) * scale;
        const leading = @as(f64, @floatFromInt(face.metrics.line_gap)) * scale;
        for (clusters.clusters, 0..) |cluster, i| {
            const curr = fixed(scale * @as(f64, @floatFromInt(cluster.pen_x)));
            const next = fixed(scale * @as(f64, @floatFromInt(cluster.pen_x + cluster.advance)));
            out[i] = .{
                .byte_start = cluster.byte_start,
                .byte_end = cluster.byte_end,
                .scalar = cluster.scalar,
                .glyph_id = cluster.glyph,
                .pen_x = cluster.pen_x,
                .advance = cluster.advance,
                .x_64 = curr,
                .advance_64 = next - curr,
                .has_ink = ink[i],
            };
        }
        return .{ .run = .{
            .face_id = id,
            .units_per_em = face.metrics.units_per_em,
            .ascent_64 = fixed(asc),
            .descent_64 = fixed(desc),
            .normal_line_height = @intFromFloat(@ceil(asc + desc + leading)),
            .total_advance_64 = fixed(scale * @as(f64, @floatFromInt(clusters.advance))),
            .placements = out[0..clusters.clusters.len],
        } };
    }

    fn positionPassiveDefaultSerif(raw: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const held = self.passive_default_serif orelse return null;
        return passive_serif.measure(held, passive_serif_face_id, req, out);
    }

    fn capturedZeroAdvance(ctx: *const anyopaque, family: @FieldType(font_contract.FontRequest, "family"), px: f64, weight: f64) ?u32 {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        const faces = self.captured orelse return null;
        if (!std.math.isFinite(px) or px < 8 or px > 96 or px != @floor(px)) return null;
        const id = faces.select(.{ .family = family, .font_px = px, .weight = weight, .text = "0" }) orelse return null;
        if (id < CapturedFonts.first_id or !faces.calibrated_zero[id - CapturedFonts.first_id]) return null;
        const face = faces.nativeFace(id) orelse return null;
        const advance = face.metrics.advanceForCodepoint('0') orelse return null;
        // Same two-stage app-unit/device-grid rounding already used by
        // trusted downloaded-font shaping. There is no glyph-pair tracking.
        var slot: [1]ascii_run.Slot = undefined;
        return ascii_run.positionDownloaded(&.{.{ .hmtx_advance = advance, .gpos_delta = 0 }}, face.metrics.units_per_em, @intFromFloat(px), &slot) catch null;
    }

    fn ahemXHeight64(ctx: *const anyopaque, family: @FieldType(font_contract.FontRequest, "family"), px: f64, weight: f64) ?u32 {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        const stack = family orelse return null;
        const first = stack.at(0) orelse return null;
        if (first != .name or !std.ascii.eqlIgnoreCase(first.name, "Ahem") or weight != 400 or
            !std.math.isFinite(px) or px < 8 or px > 96) return null;
        const face = self.ahem orelse return null;
        const h = face.metrics.x_height orelse return null;
        const scaled = px * @as(f64, @floatFromInt(h)) * 64 / @as(f64, @floatFromInt(face.metrics.units_per_em));
        // Until fractional app-unit rules are compared with the browser,
        // only transport measurements exact on the existing 1/64 lattice.
        if (scaled <= 0 or scaled != @floor(scaled)) return null;
        return @intFromFloat(scaled);
    }

    pub fn provider(self: *const FontSet) font_contract.TextMetricsProvider {
        if (self.stock) |stock| return .{
            .ctx = self,
            .resolve = resolveStock,
            .position_command_badge = positionStockCommandBadge,
            .position_tracked_mono_digits = if (stock.host.profile == .tailwind) positionTrackedMonoDigits else null,
            .position_ascii = positionStock,
            .position_single_nbsp = positionStockNbsp,
            .position_latin_prose = positionStockLatinApostrophe,
            .position_archive_latin_prose = positionArchiveStockApostrophe,
            .position_archive_placeholder_ink = positionArchivePlaceholderInk,
            .measure_archive_regular_ligatures = measureArchiveRegularLigatures,
            .measure_archive_emphasis = measureArchiveEmphasis,
            .measure_archive_nonbreaking_prose = measureArchiveNonbreakingProse,
            .archive_ink_vertical_support = archiveInkVerticalSupport,
            .archive_pre_inline_upper = archivePreInlineUpper,
            .measure_tailwind_ua_italic = if (stock.host.profile == .tailwind and self.stock_italic != null) measureTailwindItalic else null,
            .measure_tailwind_pre = if (stock.host.profile == .tailwind) measureTailwindPre else null,
            .archive_pre_fragment_inline_64 = archivePreFragmentInline64,
        };
        if (self.ordinary_stock_default_serif) return .{
            .ctx = self,
            .resolve = resolveOrdinaryStockSerif,
            .position_local_ascii = positionOrdinaryStockSerif,
            .ordinary_stock_default_serif = true,
        };
        return .{
            .ctx = self,
            .resolve = resolve,
            .position_passive_default_serif = if (self.passive_default_serif != null) positionPassiveDefaultSerif else null,
            .ahem_x_height_64 = if (self.ahem != null) ahemXHeight64 else null,
            .font_zero_advance_64 = if (self.captured != null) capturedZeroAdvance else null,
            .position_ascii = if (self.captured != null) positionAscii else null,
            .position_captured_latin_clusters = if (self.captured != null) positionCapturedLatinClusters else null,
            .position_decimal_label = if (self.captured != null) positionDecimalLabel else null,
            .position_card_single_ascii = if (self.captured != null) positionCapturedSingleAscii else null,
            .position_local_ascii = if (self.captured == null and self.regular_sfnt != null) positionLocalAscii else null,
            .resolve_isolated_cyrillic = if (self.captured == null and self.regular_sfnt != null) resolveIsolatedCyrillic else null,
            .position_local_code_ascii = if (self.captured == null and self.regular_sfnt != null) positionLocalCodeAscii else null,
            .position_table_ascii = if (self.captured == null and self.regular_sfnt != null) positionTableAscii else null,
            .punctuation_fallback = self.punctuation_fallback != null,
        };
    }

    /// Scoped to an explicit-line-height regular-weight LTR punctuation
    /// run. Its strut is already populated from pinned Noto Sans. Each
    /// missing scalar must be available in explicitly registered Noto Sans
    /// Math, in its own isolated one-glyph fallback run. This pinned fallback
    /// has mark/mkmk GPOS but no pair positioning; combining marks are excluded.
    /// Its alternate, full-width and RTL substitutions are not active here.
    fn resolvePunctuationFallback(self: *const FontSet, req: font_contract.FontRequest, primary: *const Face, out: *font_contract.FaceMetrics) bool {
        const registered = if (self.punctuation_fallback) |*f| f else return false;
        const fallback = &registered.face;
        const allowed = req.punctuation orelse return false;
        if (!req.allow_punctuation_fallback or out.face_id != 1 or req.weight != 400) return false;
        const Prior = struct { id: u32, glyph: u16, punctuation: bool };
        var prior: ?Prior = null;
        var saw_fallback = false;
        var cursor: usize = 0;
        var outline_scratch: [4096]Segment = undefined;
        while (cursor < req.text.len) {
            const len = std.unicode.utf8ByteSequenceLength(req.text[cursor]) catch return false;
            if (len > req.text.len - cursor) return false;
            const cp = std.unicode.utf8Decode(req.text[cursor..][0..len]) catch return false;
            const is_punct = cp > 0x7f and allowed(cp);
            if (!(cp >= ' ' and cp <= '~') and !is_punct) return false;
            const primary_glyph = primary.metrics.glyphForCodepoint(cp);
            const uses_fallback = primary_glyph == null or primary_glyph.? == 0;
            if (uses_fallback and (!is_punct or !registered.supports(cp))) return false;
            const face = if (uses_fallback) fallback else primary;
            const face_id = if (uses_fallback) registered.id else out.face_id;
            const glyph = if (uses_fallback) (face.metrics.glyphForCodepoint(cp) orelse return false) else primary_glyph.?;
            if (glyph == 0) return false;
            const advance = face.metrics.advanceForGlyph(glyph) orelse return false;
            if (advance == 0) return false;
            if (prior) |prev| {
                // Multi-glyph fallback shaping not attested. Known positioning
                // in an adjacent pair that stays in the primary face also
                // remains a refusal.
                if (uses_fallback and prev.id == face_id) return false;
                if (!uses_fallback and prev.id == face_id and (prev.punctuation or is_punct) and
                    @import("kern_guard.zig").rejects(face_id, prev.glyph, glyph)) return false;
            }
            if (uses_fallback and (face.outlines.glyphSegments(glyph, &outline_scratch) catch return false).len == 0) return false;
            if (len > 1) {
                if (out.unicode_count == out.unicode.len) return false;
                const scale = req.font_px / @as(f64, @floatFromInt(face.metrics.units_per_em));
                out.unicode[out.unicode_count] = .{
                    .byte_start = cursor,
                    .byte_len = len,
                    .glyph_id = glyph,
                    .advance_64 = fixed(scale * @as(f64, @floatFromInt(advance))),
                    .fallback_face_id = if (uses_fallback) face_id else null,
                };
                out.unicode_count += 1;
            }
            saw_fallback = saw_fallback or uses_fallback;
            prior = .{ .id = face_id, .glyph = glyph, .punctuation = is_punct };
            cursor += len;
        }
        return saw_fallback;
    }

    /// SHA-pinned Ahem has no GPOS/GSUB. Accept a missing mark only
    /// if an actual canonically equivalent precomposed glyph exists.
    /// Selection and labels still refer to the immutable input bytes.
    fn bindAhemCanonicalPairs(face: *const Face, req: font_contract.FontRequest, out: *font_contract.FaceMetrics) bool {
        const pairs = @import("canonical_ahem_pairs.zig");
        const scale = req.font_px / @as(f64, @floatFromInt(face.metrics.units_per_em));
        var resolved = out.*;
        var saw_pair = false;
        var cursor: usize = 0;
        var scalars: usize = 0;
        var outline_scratch: [4096]Segment = undefined;
        while (cursor < req.text.len) {
            scalars += 1;
            if (scalars > max_latin_clusters) return false;
            const len = std.unicode.utf8ByteSequenceLength(req.text[cursor]) catch return false;
            if (len > req.text.len - cursor) return false;
            var cp = std.unicode.utf8Decode(req.text[cursor..][0..len]) catch return false;
            var width: u8 = len;
            var source: @FieldType(font_contract.UnicodeGlyph, "source") = .scalar;
            if (cp < 128 and std.ascii.isAlphabetic(@intCast(cp)) and cursor + 1 < req.text.len and req.text[cursor + 1] >= 0x80) {
                const mark_len = std.unicode.utf8ByteSequenceLength(req.text[cursor + 1]) catch return false;
                if (mark_len > req.text.len - cursor - 1) return false;
                const mark = std.unicode.utf8Decode(req.text[cursor + 1 ..][0..mark_len]) catch return false;
                if (pairs.lookup(cp, mark)) |composed| {
                    if (face.metrics.glyphForCodepoint(mark) != null or face.metrics.glyphForCodepoint(cp) == null) return false;
                    cp = composed;
                    width += mark_len;
                    source = .ascii_base_mark_pair;
                    saw_pair = true;
                }
            }
            if (source == .scalar and !latin.isDirectScalar(cp)) return false;
            const id = face.metrics.glyphForCodepoint(cp) orelse return false;
            const advance = face.metrics.advanceForGlyph(id) orelse return false;
            if (advance == 0) return false;
            if (width > 1) {
                if (resolved.unicode_count == resolved.unicode.len) return false;
                _ = face.outlines.glyphSegments(id, &outline_scratch) catch return false;
                resolved.unicode[resolved.unicode_count] = .{
                    .byte_start = cursor,
                    .byte_len = width,
                    .glyph_id = id,
                    .advance_64 = fixed(scale * @as(f64, @floatFromInt(advance))),
                    .source = source,
                };
                resolved.unicode_count += 1;
            }
            cursor += width;
        }
        if (!saw_pair) return false;
        out.* = resolved;
        return true;
    }

    fn positionAscii(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        return positionCapturedAscii(ctx, req, out, false);
    }

    fn positionCapturedSingleAscii(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (req.text.len != 1 or req.text[0] <= ' ' or req.text[0] > '~') return null;
        return positionCapturedAscii(ctx, req, out, true);
    }

    fn positionDecimalLabel(raw: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        return self.positionCapturedDecimalLabel(req, out);
    }

    /// Measured normal-feature decimal label. A complete glyph run is
    /// verified and kerned, not synthesized from single-digit widths.
    pub fn positionCapturedDecimalLabel(self: *const FontSet, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (req.text.len < 2 or req.text.len > 12 or !req.features.isNormal() or req.ligatures != .normal or req.letter_spacing_px != 0)
            return null;
        for (req.text) |c| if (!std.ascii.isDigit(c)) return null;
        const face = positionCapturedAscii(self, req, out, true) orelse return null;
        const captured = self.captured orelse return null;
        if (!captured.inline_band_ink[face.face_id - CapturedFonts.first_id] or
            req.weight != 600 or (req.font_px != 32 and req.font_px != 48)) return null;
        return face;
    }

    fn positionCapturedAscii(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph, allow_single: bool) ?font_contract.FaceMetrics {
        if (!req.features.isNormal()) return null;
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        const captured = self.captured orelse return null;
        if (req.text.len < (if (allow_single) @as(usize, 1) else 2) or req.text.len > ascii_run.limit or req.text.len != out.len or
            !std.math.isFinite(req.font_px) or req.font_px < 8 or req.font_px > 96 or req.font_px != @floor(req.font_px) or
            req.allow_latin or req.allow_ahem) return null;
        const first = for (req.text, 0..) |c, i| {
            if (allow_single or std.ascii.isAlphabetic(c)) break i;
        } else return null;
        var representative = req;
        representative.text = req.text[first..][0..1];
        var positioned_metrics = resolve(ctx, representative) orelse return null;
        const id = positioned_metrics.face_id - CapturedFonts.first_id;
        const font = captured.nativeFace(positioned_metrics.face_id) orelse return null;
        const sfnt = captured.registry.preparedBytes(@fromBackingInt(@intCast(id))) orelse return null;
        var glyphs: [ascii_run.limit]u16 = undefined;
        var steps: [ascii_run.limit]ascii_run.Step = undefined;
        var slots: [ascii_run.limit]ascii_run.Slot = undefined;
        for (req.text, 0..) |byte, i| {
            if (byte < ' ' or byte > '~') return null;
            if (byte != ' ') {
                representative.text = req.text[i..][0..1];
                if (captured.select(representative) != positioned_metrics.face_id) return null;
            }
            glyphs[i] = font.glyph(byte) catch return null;
        }
        if (req.ligatures == .none)
            ascii_identity.verifyWithoutOptionalLigatures(sfnt, glyphs[0..out.len], false) catch return null
        else
            ascii_identity.verify(sfnt, glyphs[0..out.len]) catch return null;
        const pairs = pair_position.PairTable.fromSfnt(sfnt) catch return null;
        for (req.text, 0..) |byte, i| {
            steps[i] = .{
                .hmtx_advance = font.metrics.advanceForCodepoint(byte) orelse return null,
                .gpos_delta = if (i + 1 == out.len) 0 else pairs.adjustment(glyphs[i], glyphs[i + 1]) catch return null,
            };
        }
        _ = ascii_run.positionTracked(steps[0..out.len], font.metrics.units_per_em, @intFromFloat(req.font_px), req.letter_spacing_px, slots[0..out.len]) catch return null;
        if (req.measure_clip_ink or req.measure_outline_run_ink) {
            const ink = capturedInkHull(font, req.font_px, glyphs[0..out.len], slots[0..out.len]) orelse return null;
            if (req.measure_clip_ink) positioned_metrics.clipped_run_right_ink_64 = @intCast(@max(0, if (ink) |box| box.right_64 else 0));
            if (req.measure_outline_run_ink) positioned_metrics.measured_outline_run_ink = ink;
        }
        for (out, slots[0..out.len]) |*glyph, slot| glyph.* = .{
            .layout_advance_64 = slot.layout_advance_64,
            .draw_pen_65536 = slot.draw_pen_65536,
        };
        positioned_metrics.pinned_capture_integral_baseline = captured.calibrated_integral_baseline[id];
        return positioned_metrics;
    }

    noinline fn capturedInkHull(font: *const capture.StaticFace, size_px: f64, glyphs: []const u16, glyph_slots: []const ascii_run.Slot) ??font_contract.OutlineRunInk {
        if (glyphs.len != glyph_slots.len) return null;
        const em: i64 = font.metrics.units_per_em;
        const size: i64 = @intFromFloat(size_px);
        const divisor = em * 1024; // fixed-65536 pens to px64.
        var ink: ?font_contract.OutlineRunInk = null;
        for (glyphs, glyph_slots) |glyph, slot| {
            if ((font.outlines.designBounds(glyph) catch return null)) |bounds| {
                const pen = @as(i64, slot.draw_pen_65536) * em;
                const unit = size * 65536;
                const box: font_contract.OutlineRunInk = .{
                    .left_64 = std.math.cast(i32, @divFloor(pen + @as(i64, bounds.x_min) * unit, divisor)) orelse return null,
                    .top_64 = std.math.cast(i32, @divFloor(-@as(i64, bounds.y_max) * unit, divisor)) orelse return null,
                    .right_64 = std.math.cast(i32, -@divFloor(-(pen + @as(i64, bounds.x_max) * unit), divisor)) orelse return null,
                    .bottom_64 = std.math.cast(i32, -@divFloor(@as(i64, bounds.y_min) * unit, divisor)) orelse return null,
                };
                if (ink) |accumulated| {
                    ink = .{
                        .left_64 = @min(accumulated.left_64, box.left_64),
                        .top_64 = @min(accumulated.top_64, box.top_64),
                        .right_64 = @max(accumulated.right_64, box.right_64),
                        .bottom_64 = @max(accumulated.bottom_64, box.bottom_64),
                    };
                } else ink = box;
            }
        }
        return @as(?font_contract.OutlineRunInk, ink);
    }

    /// Private owned-font path: keep every scalar in the actually selected
    /// captured face, and publish final glyphs only after identity/feature,
    /// pair positioning, native outline and source span verification.
    noinline fn positionCapturedLatinClusters(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.CapturedGlyphCluster) ?font_contract.CapturedLatinRun {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        const captured = self.captured orelse return null;
        if (!req.features.isNormal() or req.allow_ahem or req.allow_punctuation_fallback or req.letter_spacing_px != 0 or
            req.text.len == 0 or req.text.len > ascii_run.limit or !std.math.isFinite(req.font_px) or
            req.font_px < 8 or req.font_px > 96 or req.font_px != @floor(req.font_px))
            return null;
        var codepoint_ends: [ascii_run.limit + 1]u16 = undefined;
        codepoint_ends[0] = 0;
        var cmap_run: [ascii_run.limit]u16 = undefined;
        var selected: ?u32 = null;
        var off: usize = 0;
        var scalar_len: usize = 0;
        while (off < req.text.len) {
            const n = std.unicode.utf8ByteSequenceLength(req.text[off]) catch return null;
            if (n > req.text.len - off) return null;
            const cp = std.unicode.utf8Decode(req.text[off..][0..n]) catch return null;
            if (!latin.isDirectScalar(cp)) return null;
            const id = captured.selectScalar(req, cp) orelse return null;
            if (selected != null and id != selected.?) return null;
            selected = id;
            const f = captured.nativeFace(id) orelse return null;
            const glyph = f.metrics.glyphForCodepoint(cp) orelse return null;
            if (glyph == 0) return null;
            cmap_run[scalar_len] = glyph;
            scalar_len += 1;
            off += n;
            codepoint_ends[scalar_len] = @intCast(off);
        }
        if (scalar_len > out.len) return null; // stage any worst-case output privately
        const id = selected orelse return null;
        const f = captured.nativeFace(id) orelse return null;
        const numeric_id = id - CapturedFonts.first_id;
        const sfnt = captured.registry.preparedBytes(@fromBackingInt(@intCast(numeric_id))) orelse return null;
        const original = cmap_run[0..scalar_len];
        var replacement: [ascii_run.limit]u16 = undefined;
        var scalars_per_cluster: [ascii_run.limit]u8 = @splat(1);
        const shaped = shaped: {
            if (req.ligatures == .none) {
                ascii_identity.verifyPinnedStockUnsubstitutedIdentity(sfnt, original, &.{}, true) catch return null;
                break :shaped original;
            }
            if (req.ligatures != .normal) return null;
            ascii_identity.verifyPinnedStockReference(sfnt, original) catch |failure| {
                if (failure != error.SubstitutionNeeded) return null;
                const used = ascii_identity.applyPinnedLatinLigatureClusters(sfnt, original, &replacement, &scalars_per_cluster) catch return null;
                break :shaped replacement[0..used];
            };
            break :shaped original;
        };
        const pairs = pair_position.PairTable.fromPinnedStockMarkFree(sfnt, shaped) catch return null;
        var steps: [ascii_run.limit]ascii_run.Step = undefined;
        var positions: [ascii_run.limit]ascii_run.Slot = undefined;
        for (shaped, 0..) |g, i| steps[i] = .{
            .hmtx_advance = f.metrics.advanceForGlyph(g) orelse return null,
            .gpos_delta = if (i + 1 == shaped.len) 0 else pairs.adjustment(g, shaped[i + 1]) catch return null,
        };
        const width = ascii_run.positionDownloaded(steps[0..shaped.len], f.metrics.units_per_em, @intFromFloat(req.font_px), positions[0..shaped.len]) catch return null;
        const metric = f.metrics;
        const scale = req.font_px / @as(f64, @floatFromInt(metric.units_per_em));
        const asc = @as(f64, @floatFromInt(metric.ascent)) * scale;
        const desc = @as(f64, @floatFromInt(-@as(i32, metric.descent))) * scale;
        const leading = @as(f64, @floatFromInt(metric.line_gap)) * scale;
        var face: font_contract.FaceMetrics = .{
            .face_id = id,
            .ascent_64 = fixed(asc),
            .descent_64 = fixed(desc),
            .normal_line_height = @intFromFloat(@ceil(asc + desc + leading)),
            .pinned_capture_integral_baseline = captured.calibrated_integral_baseline[numeric_id],
            .advances_64 = @splat(0),
        };
        for (&face.advances_64, 0..) |*advance, i| {
            const nominal = metric.advanceForCodepoint(@as(u8, @intCast(' ' + i))) orelse continue;
            advance.* = fixed(@as(f64, @floatFromInt(nominal)) * scale);
        }
        if (req.measure_clip_ink or req.measure_outline_run_ink) {
            const ink = capturedInkHull(f, req.font_px, shaped, positions[0..shaped.len]) orelse return null;
            if (req.measure_clip_ink) face.clipped_run_right_ink_64 = @intCast(@max(0, if (ink) |bounds| bounds.right_64 else 0));
            if (req.measure_outline_run_ink) face.measured_outline_run_ink = ink;
        }
        var staged: [ascii_run.limit]font_contract.CapturedGlyphCluster = undefined;
        var total: usize = 0;
        for (shaped, scalars_per_cluster[0..shaped.len], positions[0..shaped.len], staged[0..shaped.len]) |glyph, count, pos, *dest| {
            if (count == 0 or count > 4 or total + count > scalar_len or pos.layout_advance_64 == 0)
                return null;
            const byte = codepoint_ends[total];
            const end_byte = codepoint_ends[total + count];
            if (end_byte <= byte) return null;
            if (count > 1) {
                // No unproved cross-script or cross-word clusters can
                // borrow the renderer's bounded simple Latin ligature.
                for (req.text[byte..end_byte]) |ch| if (!std.ascii.isAlphabetic(ch)) return null;
            }
            dest.* = .{ .byte_start = byte, .byte_len = @intCast(end_byte - byte), .glyph_id = glyph, .layout_advance_64 = pos.layout_advance_64, .draw_pen_65536 = pos.draw_pen_65536 };
            total += count;
        }
        if (total != scalar_len) return null;
        @memcpy(out[0..shaped.len], staged[0..shaped.len]);
        return .{ .cluster_count = @intCast(shaped.len), .width_64 = width, .face = face };
    }

    fn resolveOrdinaryStockSerif(ctx: *const anyopaque, req: font_contract.FontRequest) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        if (!self.ordinary_stock_default_serif) return null;
        const id = ordinary_serif.faceId(req) orelse return null;
        const bytes = if (id == 1) self.regular_sfnt orelse return null else self.bold_sfnt orelse return null;
        return ordinary_serif.nominal(self.faceAt(id) orelse return null, bytes, id, req);
    }

    fn positionOrdinaryStockSerif(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        if (!self.ordinary_stock_default_serif) return null;
        const id = ordinary_serif.faceId(req) orelse return null;
        const bytes = if (id == 1) self.regular_sfnt orelse return null else self.bold_sfnt orelse return null;
        return ordinary_serif.positioned(self.faceAt(id) orelse return null, bytes, id, req, out);
    }

    fn positionLocalAscii(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (!req.features.isNormal()) return null;
        return positionLocalNotoBound(ctx, req, out, false, false, &.{});
    }

    fn positionTableAscii(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (req.ligatures != .normal) return null;
        // No break opportunity or bidi shaping must be invented for this
        // single-token table run. Commas between digits and a lone # use ASCII.
        for (req.text) |c| if (!std.ascii.isAlphanumeric(c) and c != ',' and c != '#') return null;
        return positionLocalNotoBound(ctx, req, out, true, true, &.{});
    }

    fn positionLocalCodeAscii(ctx: *const anyopaque, req: font_contract.FontRequest, boundaries: []const u16, out: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (!req.features.isNormal() or req.ligatures != .normal) return null;
        return positionLocalNotoBound(ctx, req, out, true, false, boundaries);
    }
    fn positionLocalNotoBound(ctx: *const anyopaque, req: font_contract.FontRequest, out: []font_contract.PositionedAsciiGlyph, neutral_ok: bool, table_run: bool, boundaries: []const u16) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        if (self.captured != null) return null;
        if (req.text.len == 0 or req.text.len > ascii_run.limit or req.text.len != out.len or
            !std.math.isFinite(req.font_px) or req.font_px < 8 or req.font_px > 96 or req.font_px != @floor(req.font_px) or
            req.allow_latin or req.allow_ahem or req.allow_punctuation_fallback or req.letter_spacing_px != 0) return null;
        var saw_alpha = false;
        for (req.text) |byte| {
            if (byte < ' ' or byte > '~') return null;
            saw_alpha = saw_alpha or std.ascii.isAlphabetic(byte);
        }
        if (!saw_alpha and !neutral_ok) return null;
        var metrics_for_run = resolve(ctx, req) orelse return null;
        const sfnt = switch (metrics_for_run.face_id) {
            1 => self.regular_sfnt orelse return null,
            2 => self.bold_sfnt orelse return null,
            else => return null,
        };
        const font = self.faceAt(metrics_for_run.face_id) orelse return null;
        var glyphs: [ascii_run.limit]u16 = undefined;
        for (req.text, 0..) |byte, i| glyphs[i] = font.glyph(byte) catch return null;
        const proven = glyphs[0..out.len];
        if (!saw_alpha)
            ascii_identity.verifyPinnedLocalNotoNeutral(sfnt, proven) catch return null
        else if (req.ligatures == .none)
            ascii_identity.verifyWithoutOptionalLigatures(sfnt, proven, true) catch return null
        else
            ascii_identity.verifyPinnedLocalNoto(sfnt, proven) catch return null;
        const pairs = pair_position.PairTable.fromSfntForRun(sfnt, proven) catch return null;
        var steps: [ascii_run.limit]ascii_run.Step = undefined;
        for (proven, 0..) |g, i| steps[i] = .{
            .hmtx_advance = font.metrics.advanceForGlyph(g) orelse return null,
            .gpos_delta = if (i + 1 == proven.len) 0 else pairs.adjustment(g, proven[i + 1]) catch return null,
        };
        if (!saw_alpha) {
            const common = pair_position.PairTable.fromDefaultScriptForRun(sfnt, proven) catch return null;
            for (steps[0 .. out.len - 1], 0..) |step, i| {
                const adjustment = common.adjustment(proven[i], proven[i + 1]) catch return null;
                if (step.gpos_delta != adjustment) return null;
            }
        }
        var previous: u16 = 0;
        for (boundaries) |at| {
            if (at <= previous or at >= out.len or steps[at - 1].gpos_delta != 0) return null;
            previous = at;
        }
        var slots: [ascii_run.limit]ascii_run.Slot = undefined;
        const cursor = ascii_run.positionLocalNoto(steps[0..out.len], font.metrics.units_per_em, @intFromFloat(req.font_px), slots[0..out.len]) catch return null;
        for (out, slots[0..out.len]) |*glyph, slot| glyph.* = .{
            .layout_advance_64 = slot.layout_advance_64,
            .draw_pen_65536 = slot.draw_pen_65536,
        };
        if (req.measure_positioned_inline_ink) {
            const em: i64 = font.metrics.units_per_em;
            const size: i64 = @intFromFloat(req.font_px);
            const denominator = em * 1024;
            var above: i64 = 0;
            var below: i64 = 0;
            var right: i64 = 0;
            for (proven, slots[0..out.len], req.text) |glyph, slot, byte| {
                const bounds = (font.outlines.designBounds(glyph) catch return null) orelse {
                    if (byte != ' ') return null;
                    continue;
                };
                const pen = @as(i64, slot.draw_pen_65536) * em;
                const min_x = pen + @as(i64, bounds.x_min) * size * 65536;
                if (min_x < 0) return null;
                const max_x = pen + @as(i64, bounds.x_max) * size * 65536;
                right = @max(right, -@divFloor(-max_x, denominator));
                above = @max(above, -@divFloor(-@as(i64, bounds.y_max) * size * 64, em));
                below = @max(below, -@divFloor(@as(i64, bounds.y_min) * size * 64, em));
            }
            metrics_for_run.positioned_inline_ink = .{
                .above = std.math.cast(u32, above) orelse return null,
                .below = std.math.cast(u32, below) orelse return null,
                .right = std.math.cast(u32, right) orelse return null,
            };
        }
        if (table_run) {
            const scale = req.font_px / @as(f64, @floatFromInt(font.metrics.units_per_em));
            var above: u32 = 0;
            var below: u32 = 0;
            for (proven, slots[0..out.len]) |glyph, slot| {
                const ink = (font.outlines.designBounds(glyph) catch return null) orelse return null;
                const x = @as(f64, @floatFromInt(slot.draw_pen_65536)) / 1024;
                if (x + @as(f64, @floatFromInt(ink.x_min)) * scale * 64 < 0 or
                    x + @as(f64, @floatFromInt(ink.x_max)) * scale * 64 > @as(f64, @floatFromInt(cursor))) return null;
                above = @max(above, @as(u32, @intFromFloat(@ceil(@max(0, @as(f64, @floatFromInt(ink.y_max)) * scale * 64)))));
                below = @max(below, @as(u32, @intFromFloat(@ceil(@max(0, -@as(f64, @floatFromInt(ink.y_min)) * scale * 64)))));
            }
            metrics_for_run.ordinary_single_line_ink = .{ .above = above, .below = below };
        }
        return metrics_for_run;
    }

    fn archiveInkVerticalSupport(raw: *const anyopaque, face_id: u32, px: f64) ?[2]u32 {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const held = self.stock orelse return null;
        if (!held.source.finished() or held.host.profile != .react or
            face_id < first_stock_face_id or face_id >= first_stock_face_id + 2 or
            !std.math.isFinite(px) or px < 8 or px > 96) return null;
        const f = held.host.face(@fromBackingInt(@intCast(face_id - first_stock_face_id))).view.metrics;
        if (f.glyph_y_min >= f.glyph_y_max or f.glyph_y_min < -2 * @as(i32, f.units_per_em) or f.glyph_y_max > 2 * @as(i32, f.units_per_em))
            return null;
        const scale = px * 64 / @as(f64, @floatFromInt(f.units_per_em));
        return .{ @intFromFloat(@ceil(@as(f64, @floatFromInt(@max(f.glyph_y_max, 0))) * scale)), @intFromFloat(@ceil(@as(f64, @floatFromInt(-@min(@as(i32, f.glyph_y_min), 0))) * scale)) };
    }

    fn measureArchiveNonbreakingProse(raw: *const anyopaque, req: font_contract.FontRequest) ?font_contract.MeasuredArchiveProse {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const stock = self.stock orelse return null;
        const copyright = std.mem.indexOf(u8, req.text, "©") != null;
        if (stock.host.profile != .react or (req.weight != 400 and !(copyright and req.weight == 500)) or req.ligatures != .normal or
            req.letter_spacing_px != 0 or !req.features.isNormal() or req.text.len < 2 or req.text.len > stock_fallback.limit or
            req.measure_positioned_inline_ink) return null;
        var face_request = req;
        face_request.text = "A";
        const id = self.selectStockFace(face_request) orelse return null;
        if (id != .inter_regular) return null;
        const font = stock.host.face(id);
        var source: [stock_fallback.limit]u16 = undefined;
        var n: usize = 0;
        var has_authored_nonascii = false;
        var chars = (std.unicode.Utf8View.init(req.text) catch return null).iterator();
        while (chars.nextCodepoint()) |cp| {
            if ((cp < ' ' or cp > '~') and cp != 0x00a0 and cp != 0x2019 and cp != 0x2014 and cp != 0x00a9) return null;
            has_authored_nonascii = has_authored_nonascii or cp == 0x00a0 or cp == 0x2014 or cp == 0x2019 or cp == 0x00a9;
            source[n] = font.view.metrics.glyphForCodepoint(cp) orelse return null;
            n += 1;
        }
        if (!has_authored_nonascii or n < 2) return null;
        var replaced: [stock_fallback.limit]u16 = undefined;
        const original = source[0..n];
        const run = use: {
            ascii_identity.verifyPinnedStockReference(font.sfnt, original) catch |err| {
                if (err != error.SubstitutionNeeded) return null;
                const k = ascii_identity.applyPinnedStockDefaultLigatures(font.sfnt, original, &replaced) catch return null;
                break :use replaced[0..k];
            };
            break :use original;
        };
        const pairs = pair_position.PairTable.fromPinnedStockMarkFree(font.sfnt, run) catch return null;
        var steps: [stock_fallback.limit]ascii_run.Step = undefined;
        var slots: [stock_fallback.limit]ascii_run.Slot = undefined;
        for (run, 0..) |g, i| steps[i] = .{
            .hmtx_advance = font.view.metrics.advanceForGlyph(g) orelse return null,
            .gpos_delta = if (i + 1 == run.len) 0 else pairs.adjustment(g, run[i + 1]) catch return null,
        };
        const scale = req.font_px;
        if (!std.math.isFinite(scale) or scale < 8 or scale > 96 or scale != @floor(scale)) return null;
        const width = ascii_run.positionLocalNoto(steps[0..run.len], font.view.metrics.units_per_em, @intFromFloat(scale), slots[0..run.len]) catch return null;
        return .{ .width = width, .face = self.stockFaceMetrics(id, scale) orelse return null };
    }

    fn measureArchiveRegularLigatures(raw: *const anyopaque, req: font_contract.FontRequest) ?font_contract.MeasuredArchiveProse {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        if (self.stock == null or self.stock.?.host.profile != .react or req.weight != 400 or
            req.ligatures != .normal or req.letter_spacing_px != 0 or !req.features.isNormal() or
            req.text.len < 2 or req.text.len > stock_fallback.limit or req.measure_positioned_inline_ink)
            return null;
        const id = self.selectStock(req) orelse return null;
        if (id != .inter_regular) return null;
        const font = self.stock.?.host.face(id);
        var source: [stock_fallback.limit]u16 = undefined;
        for (req.text, source[0..req.text.len]) |byte, *glyph| {
            if (byte < ' ' or byte > '~') return null;
            glyph.* = font.view.metrics.glyphForCodepoint(byte) orelse return null;
        }
        var rendered: [stock_fallback.limit]u16 = undefined;
        const count = ascii_identity.applyPinnedStockDefaultLigatures(font.sfnt, source[0..req.text.len], &rendered) catch return null;
        const run = rendered[0..count];
        const pairs = pair_position.PairTable.fromPinnedStockMarkFree(font.sfnt, run) catch return null;
        var steps: [stock_fallback.limit]ascii_run.Step = undefined;
        var slots: [stock_fallback.limit]ascii_run.Slot = undefined;
        for (run, 0..) |glyph, i| steps[i] = .{
            .hmtx_advance = font.view.metrics.advanceForGlyph(glyph) orelse return null,
            .gpos_delta = if (i + 1 == run.len) 0 else pairs.adjustment(glyph, run[i + 1]) catch return null,
        };
        const total = ascii_run.positionLocalTracked(steps[0..count], font.view.metrics.units_per_em, @intFromFloat(req.font_px), 0, slots[0..count]) catch return null;
        return .{ .width = total, .face = self.stockFaceMetrics(id, req.font_px) orelse return null };
    }

    fn archivePreInlineUpper(raw: *const anyopaque, req: font_contract.FontRequest) ?u32 {
        return archivePreInline(raw, req, false);
    }

    fn archivePreFragmentInline64(raw: *const anyopaque, req: font_contract.FontRequest) ?u32 {
        return archivePreInline(raw, req, true);
    }

    fn archivePreInline(raw: *const anyopaque, req: font_contract.FontRequest, comptime exact_fragment: bool) ?u32 {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        if (self.stock == null or self.stock.?.host.profile != .react or !std.math.isFinite(req.font_px) or
            req.font_px < 8 or req.font_px > 96 or req.allow_latin or req.allow_ahem or req.text.len == 0 or
            req.text.len > stock_fallback.limit or !req.features.isNormal() or req.ligatures != .normal or req.letter_spacing_px != 0)
            return null;
        var integer = req;
        integer.font_px = @ceil(req.font_px);
        // Family/weight selection is separate from proving the real
        // scalar's glyph in the authenticated monospace face.
        integer.text = "A";
        const id = self.selectStockFace(integer) orelse return null;
        if (id != .mono_regular) return null;
        const font = self.stock.?.host.face(id);
        var trace: [stock_fallback.limit]u16 = undefined;
        var maximum: u16 = 0;
        var design_total: u32 = 0;
        var count: usize = 0;
        var at: usize = 0;
        while (at < req.text.len) {
            const size = std.unicode.utf8ByteSequenceLength(req.text[at]) catch return null;
            if (size > req.text.len - at) return null;
            const scalar = std.unicode.utf8Decode(req.text[at..][0..size]) catch return null;
            if ((scalar < ' ' or scalar > '~') and scalar != 0x201c and scalar != 0x201d) return null;
            const glyph = font.view.metrics.glyphForCodepoint(scalar) orelse return null;
            if (glyph == 0) return null;
            trace[count] = glyph;
            const advance = font.view.metrics.advanceForGlyph(glyph) orelse return null;
            maximum = @max(maximum, advance);
            design_total += advance;
            at += size;
            count += 1;
        }
        const glyphs = trace[0..count];
        ascii_identity.verifyPinnedStockUnsubstitutedIdentity(font.sfnt, glyphs, &.{}, false) catch return null;
        if ((pair_position.PairTable.fromPinnedStockMarkFree(font.sfnt, glyphs) catch return null).len != 0 or
            (pair_position.PairTable.fromDefaultScriptForRun(font.sfnt, glyphs) catch return null).len != 0)
            return null;
        if (maximum == 0 or font.view.metrics.units_per_em == 0) return null;
        const upem = font.view.metrics.units_per_em;
        if (exact_fragment) {
            // The real source size is snapped to the layout lattice before
            // shaping; round each independently owned inline fragment once.
            const px64: u32 = @intFromFloat(@floor(req.font_px * 64));
            const scaled: u64 = @as(u64, px64) * design_total;
            return std.math.cast(u32, (scaled + upem - 1) / upem);
        }
        const numerator = @as(u64, @intFromFloat(integer.font_px)) * maximum;
        const cell = (numerator + upem - 1) / upem * 64;
        return std.math.cast(u32, cell * count);
    }

    fn selectStock(self: *const FontSet, req: font_contract.FontRequest) ?stock_fallback.Id {
        if (req.letter_spacing_px != 0) return null;
        return self.selectStockFace(req);
    }

    /// Font identity is independent of letter spacing. Only positionStock
    /// can consume signed spacing; all other stock callers reject it.
    fn selectStockFace(self: *const FontSet, req: font_contract.FontRequest) ?stock_fallback.Id {
        const host = self.stock orelse return null;
        if (req.synthesis) |context| if (!context.upright()) return null;
        if (!host.source.finished() or req.allow_latin or req.allow_ahem or
            !std.math.isFinite(req.font_px) or
            req.font_px < 8 or req.font_px > 96 or req.font_px != @floor(req.font_px) or
            !std.math.isFinite(req.weight) or req.weight < 1 or req.weight > 900 or req.weight != @floor(req.weight))
            return null;
        const family = req.family orelse return null;
        return switch (host.source.profile) {
            .tailwind => stock_fallback.StockFaces.select(&family, @intFromFloat(req.weight), false, host.source.binding),
            .vercel => stock_fallback.StockFaces.selectVercel(&family, @intFromFloat(req.weight), host.source.binding),
            .react => stock_fallback.StockFaces.selectReact(&family, @intFromFloat(req.weight), req.text, host.source.binding),
        };
    }

    fn stockFaceMetrics(self: *const FontSet, id: stock_fallback.Id, px: f64) ?font_contract.FaceMetrics {
        const key = first_stock_face_id + @as(u32, @backingInt(id));
        const font = (self.faceAt(key) orelse return null).metrics;
        const scale = px / @as(f64, @floatFromInt(font.units_per_em));
        const asc = @as(f64, @floatFromInt(font.ascent)) * scale;
        const desc = @as(f64, @floatFromInt(-@as(i32, font.descent))) * scale;
        const leading = @as(f64, @floatFromInt(font.line_gap)) * scale;
        return .{
            .face_id = key,
            .ascent_64 = fixed(asc),
            .descent_64 = fixed(desc),
            .normal_line_height = @intFromFloat(@ceil(asc + desc + leading)),
            .x_height_64 = if (font.x_height) |h| fixed(@as(f64, @floatFromInt(h)) * scale) else null,
            .advances_64 = @splat(0),
        };
    }

    fn resolveStock(raw: *const anyopaque, req: font_contract.FontRequest) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        if (!req.features.isNormal() or req.text.len != 1 or req.text[0] < ' ' or req.text[0] > '~' or
            (self.stock.?.host.profile == .tailwind and !std.ascii.isAlphabetic(req.text[0]))) return null;
        const id = self.selectStock(req) orelse return null;
        var slots: [1]stock_fallback.Slot = undefined;
        _ = self.stock.?.host.position(id, @intFromFloat(req.font_px), req.text, &slots) catch return null;
        var out = self.stockFaceMetrics(id, req.font_px) orelse return null;
        out.advances_64[req.text[0] - ' '] = slots[0].layout_advance_64;
        return out;
    }

    fn positionStockCommandBadge(raw: *const anyopaque, req: font_contract.FontRequest) ?font_contract.CommandBadgeGlyph {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        if (!req.features.isNormal() or req.ligatures != .normal) return null;
        const id = self.selectStock(req) orelse return null;
        if (id != .mono_bold or self.stock.?.host.profile != .react) return null;
        const command = self.stock.?.host.positionCommandBadge(@intFromFloat(req.font_px), req.text) catch return null;
        const view = self.stock.?.host.face(id).view;
        const bounds = (view.outlines.designBounds(command.glyph) catch return null) orelse return null;
        const scale = req.font_px * 64 / @as(f64, @floatFromInt(view.metrics.units_per_em));
        return .{
            .face = self.stockFaceMetrics(id, req.font_px) orelse return null,
            .glyph_id = command.glyph,
            .advance_64 = command.advance_64,
            .ink_64 = .{
                @intFromFloat(@floor(@as(f64, @floatFromInt(bounds.x_min)) * scale)),
                @intFromFloat(@floor(-@as(f64, @floatFromInt(bounds.y_max)) * scale)),
                @intFromFloat(@ceil(@as(f64, @floatFromInt(bounds.x_max)) * scale)),
                @intFromFloat(@ceil(-@as(f64, @floatFromInt(bounds.y_min)) * scale)),
            },
        };
    }

    fn positionStockNbsp(raw: *const anyopaque, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (req.features.hasReference()) return null;
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const id = self.selectStock(req) orelse return null;
        if (output.len > stock_fallback.limit or req.ligatures != .normal) return null;
        var scalars: [stock_fallback.limit]u21 = undefined;
        if (!decodeScalarSlots(req.text, scalars[0..output.len])) return null;
        var slots: [stock_fallback.limit]stock_fallback.Slot = undefined;
        var ids: [stock_fallback.limit]u16 = undefined;
        var tags: [7][4]u8 = undefined;
        _ = self.stock.?.host.positionNoBreakSpace(id, @intFromFloat(req.font_px), scalars[0..output.len], req.features.write(&tags), slots[0..output.len], ids[0..output.len]) catch return null;
        const out = self.stockFaceMetrics(id, req.font_px) orelse return null;
        for (output, slots[0..output.len], ids[0..output.len]) |*destination, source, glyph| destination.* = .{
            .layout_advance_64 = source.layout_advance_64,
            .draw_pen_65536 = source.draw_pen_65536,
            .substitute_glyph = glyph,
        };
        return out;
    }

    fn positionStockLatinApostrophe(raw: *const anyopaque, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (req.features.hasReference() or req.letter_spacing_px != 0) return null;
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const id = self.selectStockFace(req) orelse return null;
        return positionStockLatinBound(self, id, req, output, false);
    }

    fn positionArchiveStockApostrophe(raw: *const anyopaque, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const archive = self.stock orelse return null;
        if (archive.host.profile != .react or !archive.source.finished() or req.weight != 400 or
            !req.features.isNormal() or req.letter_spacing_px != 0 or
            font_contract.StockApostrophe.slots(req.text) != output.len) return null;
        var family = req;
        family.text = "A"; // face identification only
        const id = self.selectStockFace(family) orelse return null;
        if (id != .inter_regular) return null;
        // Real Unicode cmap/GPOS on the unchanged authored bytes.
        return positionStockLatinBound(self, id, req, output, true);
    }

    fn positionStockLatinBound(self: *const FontSet, id: stock_fallback.Id, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph, react_archive: bool) ?font_contract.FaceMetrics {
        if (output.len > stock_fallback.limit or req.ligatures != .normal) return null;
        var scalars: [stock_fallback.limit]u21 = undefined;
        if (!decodeScalarSlots(req.text, scalars[0..output.len])) return null;
        var slots: [stock_fallback.limit]stock_fallback.Slot = undefined;
        var ids: [stock_fallback.limit]u16 = undefined;
        var tags: [7][4]u8 = undefined;
        const enabled = req.features.write(&tags);
        if (req.text.len == 1 and (req.text[0] == '.' or req.text[0] == ' ' or req.text[0] == ',')) {
            _ = self.stock.?.host.positionLatinNeutralSingleton(id, @intFromFloat(req.font_px), req.text[0], enabled, slots[0..output.len], ids[0..output.len]) catch return null;
        } else if (react_archive) {
            _ = self.stock.?.host.positionReactArchiveApostrophe(id, @intFromFloat(req.font_px), scalars[0..output.len], slots[0..output.len], ids[0..output.len]) catch return null;
        } else {
            _ = self.stock.?.host.positionLatinApostrophe(id, @intFromFloat(req.font_px), scalars[0..output.len], enabled, slots[0..output.len], ids[0..output.len]) catch return null;
        }
        const out = self.stockFaceMetrics(id, req.font_px) orelse return null;
        for (output, slots[0..output.len], ids[0..output.len]) |*destination, source, glyph| destination.* = .{
            .layout_advance_64 = source.layout_advance_64,
            .draw_pen_65536 = source.draw_pen_65536,
            .substitute_glyph = glyph,
        };
        return out;
    }

    fn decodeScalarSlots(text: []const u8, scalars: []u21) bool {
        var at: usize = 0;
        for (scalars) |*cp| {
            if (at == text.len) return false;
            const len = std.unicode.utf8ByteSequenceLength(text[at]) catch return false;
            if (len > text.len - at) return false;
            cp.* = std.unicode.utf8Decode(text[at..][0..len]) catch return false;
            at += len;
        }
        return at == text.len;
    }

    /// Exact host-pinned outlines from the real glyphs that the native
    /// writer uses. Hull all actual quadratic controls; do not infer a
    /// line strut or substitute a nominal glyph's bbox.
    noinline fn stockPositionedInkHull(face: Face, px: u16, text: []const u8, slots: []const stock_fallback.Slot, ids: []const u16) ?[3]u32 {
        var segments: [4096]outline.Segment = undefined;
        return stockInkHullWithScratch(face, px, text, slots, ids, &segments);
    }

    noinline fn archivePlaceholderInkHull(face: Face, px: u16, text: []const u8, slots: []const stock_fallback.Slot, ids: []const u16) ?[3]u32 {
        const allocator = std.heap.page_allocator;
        const segments = allocator.alloc(outline.Segment, 4096) catch return null;
        defer allocator.free(segments);
        return stockInkHullWithScratch(face, px, text, slots, ids, segments);
    }

    noinline fn stockInkHullWithScratch(face: Face, px: u16, text: []const u8, slots: []const stock_fallback.Slot, ids: []const u16, segments: []outline.Segment) ?[3]u32 {
        var upper: i64 = 0;
        var lower: i64 = 0;
        var right: i64 = 0;
        const em = @as(i64, face.metrics.units_per_em);
        const divisor = 2 * em * 1024;
        const xy_unit = @as(i64, px) * 64 * 1024;
        for (text, slots, ids) |byte, slot, chosen| {
            if (byte == ' ' and chosen != 0) return null;
            const id = if (chosen != 0) chosen else face.metrics.glyphForCodepoint(byte) orelse return null;
            if (id == 0) return null;
            const path = face.outlines.glyphSegments(id, segments) catch return null;
            if ((path.len == 0) != (byte == ' ')) return null;
            const pen = @as(i64, slot.draw_pen_65536) * 2 * em;
            for (path) |segment| {
                const points: [2]?outline.Point = switch (segment) {
                    .move, .line => |point| .{ point, null },
                    .quad => |curve| .{ curve.control, curve.end },
                    .close => .{ null, null },
                };
                for (points) |optional| if (optional) |point| {
                    const x = pen + @as(i64, point.x) * xy_unit;
                    const y = @as(i64, point.y) * xy_unit;
                    if (x < 0) return null;
                    right = @max(right, -@divFloor(-x, divisor));
                    upper = @max(upper, -@divFloor(-y, divisor));
                    lower = @max(lower, -@divFloor(y, divisor));
                };
            }
        }
        if (right == 0) return null;
        return .{ std.math.cast(u32, upper) orelse return null, std.math.cast(u32, lower) orelse return null, std.math.cast(u32, right) orelse return null };
    }

    fn positionTrackedMonoDigits(raw: *const anyopaque, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        if (req.font_px != 10 or req.weight != 500 or req.letter_spacing_px != 1 or
            req.ligatures != .normal or req.features.hasReference() or req.features.tabular_explicitly_disabled or
            output.len != 2 or req.measure_positioned_inline_ink or req.measure_outline_run_ink or
            req.measure_clip_ink or req.measure_nominal_vertical_ink) return null;
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const id = self.selectStockFace(req) orelse return null;
        const stock = self.stock orelse return null;
        if (stock.host.profile != .tailwind or !stock.source.binding.authenticated or id != .mono_regular) return null;
        var tags: [7][4]u8 = undefined;
        var slots: [2]stock_fallback.Slot = undefined;
        _ = stock.host.positionTrackedMonoDigits(id, 10, req.text, req.features.write(&tags), req.letter_spacing_px, &slots) catch return null;
        const face = self.stockFaceMetrics(id, req.font_px) orelse return null;
        for (output, slots) |*destination, item| destination.* = .{
            .layout_advance_64 = item.layout_advance_64,
            .draw_pen_65536 = item.draw_pen_65536,
        };
        return face;
    }

    fn positionStock(raw: *const anyopaque, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        return self.positionStockScoped(req, output, false);
    }

    fn positionArchivePlaceholderInk(raw: *const anyopaque, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(raw));
        const stock = self.stock orelse return null;
        if (!stock.source.finished() or stock.host.profile != .react or
            !req.measure_positioned_inline_ink or req.font_px != 15 or req.weight != 400 or
            !req.features.isNormal() or req.letter_spacing_px != 0 or req.ligatures != .normal)
            return null;
        return self.positionStockScoped(req, output, true);
    }

    fn positionStockScoped(self: *const FontSet, req: font_contract.FontRequest, output: []font_contract.PositionedAsciiGlyph, archive_placeholder: bool) ?font_contract.FaceMetrics {
        const id = self.selectStockFace(req) orelse return null;
        if (req.text.len < @as(usize, if (req.features.isNormal()) 2 else 1) or req.text.len > stock_fallback.limit or req.text.len != output.len) return null;
        var slots: [stock_fallback.limit]stock_fallback.Slot = undefined;
        var ids: [stock_fallback.limit]u16 = undefined;
        var tags: [7][4]u8 = undefined;
        const enabled = req.features.write(&tags);
        if (req.features.hasReference()) {
            if (req.features.mask != 0 or req.features.tabular_explicitly_disabled or req.features.reference.reserved != 0 or
                req.ligatures != .normal or req.letter_spacing_px != 0) return null;
            var mentioned: [3][4]u8 = undefined;
            _ = self.stock.?.host.positionVercelProvedAbsent(&(req.family orelse return null), @intFromFloat(req.weight), &self.stock.?.source, @intFromFloat(req.font_px), req.text, req.features.reference.writeMentioned(&mentioned), slots[0..output.len]) catch return null;
            @memset(ids[0..output.len], 0);
        } else switch (req.ligatures) {
            .normal => _ = self.stock.?.host.positionWithTracking(id, @intFromFloat(req.font_px), req.text, enabled, req.letter_spacing_px, slots[0..output.len], ids[0..output.len]) catch return null,
            .none => {
                if (req.letter_spacing_px != 0 or req.features.tabular_explicitly_disabled) return null;
                _ = self.stock.?.host.positionMonoWithoutLigatures(id, @intFromFloat(req.font_px), req.text, enabled, slots[0..output.len]) catch return null;
                @memset(ids[0..output.len], 0);
            },
        }
        var out = self.stockFaceMetrics(id, req.font_px) orelse return null;
        // The dense run retains per-occurrence positioning. Lay out only
        // mapped ASCII clusters backed by real, positive nominal hmtx
        // metrics, never a synthetic default for unmapped characters.
        if (self.stock.?.host.profile == .tailwind or self.stock.?.host.profile == .react) {
            const font = self.stock.?.host.face(id).view.metrics;
            for (req.text) |byte| {
                const glyph = font.glyphForCodepoint(byte) orelse return null;
                const units = font.advanceForGlyph(glyph) orelse return null;
                if (units == 0) return null;
                out.advances_64[byte - ' '] = fixed(@as(f64, @floatFromInt(units)) * req.font_px / @as(f64, @floatFromInt(font.units_per_em)));
            }
        }
        if (req.measure_positioned_inline_ink and self.stock.?.host.profile == .react and
            ((id == .inter_bold and req.font_px == 17 and req.weight == 700) or
                (archive_placeholder and id == .inter_regular and req.font_px == 15 and req.weight == 400)) and
            req.letter_spacing_px == 0 and req.features.isNormal())
        {
            const face = self.stock.?.host.face(id).view;
            const support = if (archive_placeholder)
                archivePlaceholderInkHull(face, @intFromFloat(req.font_px), req.text, slots[0..output.len], ids[0..output.len])
            else
                stockPositionedInkHull(face, @intFromFloat(req.font_px), req.text, slots[0..output.len], ids[0..output.len]);
            if (support) |envelope| {
                out.positioned_inline_ink = .{ .above = envelope[0], .below = envelope[1], .right = envelope[2] };
            }
        }
        for (output, slots[0..output.len], ids[0..output.len]) |*destination, source, glyph| destination.* = .{
            .layout_advance_64 = source.layout_advance_64,
            .draw_pen_65536 = source.draw_pen_65536,
            .substitute_glyph = glyph,
        };
        return out;
    }

    fn resolveIsolatedCyrillic(ctx: *const anyopaque, req: font_contract.FontRequest) ?font_contract.FaceMetrics {
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        if (self.captured != null or self.stock != null or req.allow_ahem or req.font_px != 16 or req.weight != 400 or
            req.text.len != 2 or req.letter_spacing_px != 0 or req.ligatures != .normal or !req.features.isNormal() or
            req.punctuation != null or req.allow_punctuation_fallback or
            registeredFace(req, self.bold != null, self.ahem != null) != @as(?u32, 1)) return null;
        // The measured platform route names this exact face alone. Don't
        // leapfrog aliases or other potentially available family entries.
        const family = req.family orelse return null;
        if (family.count != 1) return null;
        switch (family.at(0) orelse return null) {
            .name => |name| if (!std.ascii.eqlIgnoreCase(name, "Noto Sans")) return null,
            else => return null,
        }
        const cp = std.unicode.utf8Decode(req.text) catch return null;
        if (!(cp == 0x401 or cp == 0x451 or (cp >= 0x410 and cp <= 0x44f))) return null;
        const sfnt = self.regular_sfnt orelse return null;
        const face = self.faceAt(1) orelse return null;
        const glyph = face.metrics.glyphForCodepoint(cp) orelse return null;
        ascii_identity.verifyPinnedLocalNotoIsolatedCyrillic(sfnt, glyph) catch return null;
        const hmtx = face.metrics.advanceForGlyph(glyph) orelse return null;
        const em = face.metrics.units_per_em;
        var pos: [1]ascii_run.Slot = undefined;
        // The proof above verified actual absence of GPOS effect. Use the
        // original local-face linear advance, not nominal px64 rounding.
        const advance = ascii_run.positionLocalNoto(&.{.{ .hmtx_advance = hmtx, .gpos_delta = 0 }}, em, 16, &pos) catch return null;
        const ink = (face.outlines.designBounds(glyph) catch return null) orelse return null;
        const factor = 1024.0 / @as(f64, @floatFromInt(em));
        if (ink.x_min < 0 or @as(f64, @floatFromInt(ink.x_max)) * factor > @as(f64, @floatFromInt(advance))) return null;
        const above: u32 = @intFromFloat(@ceil(@max(0, @as(f64, @floatFromInt(ink.y_max)) * factor)));
        const below: u32 = @intFromFloat(@ceil(@max(0, -@as(f64, @floatFromInt(ink.y_min)) * factor)));
        var strut = req;
        strut.text = "";
        strut.allow_latin = false;
        var metrics_for_glyph = resolve(ctx, strut) orelse return null;
        if (metrics_for_glyph.face_id != 1 or above > metrics_for_glyph.ascent_64 or below > metrics_for_glyph.descent_64)
            return null;
        metrics_for_glyph.ordinary_cell_ink = true;
        metrics_for_glyph.ordinary_cell_extents_64 = .{ .above = above, .below = below };
        metrics_for_glyph.unicode[0] = .{ .byte_start = 0, .byte_len = 2, .glyph_id = glyph, .advance_64 = advance };
        metrics_for_glyph.unicode_count = 1;
        return metrics_for_glyph;
    }

    fn resolve(ctx: *const anyopaque, req: font_contract.FontRequest) ?font_contract.FaceMetrics {
        if (!req.features.isNormal()) return null;
        const self: *const FontSet = @ptrCast(@alignCast(ctx));
        if (!std.math.isFinite(req.font_px) or req.font_px < 8 or req.font_px > 96) return null;
        // FontSet only authorizes these supplied identities. Weight matching
        // must not manufacture a Medium face or rewrite the computed weight.
        const id = if (self.captured) |fonts| fonts.select(req) orelse return null else registeredFace(req, self.bold != null, self.ahem != null) orelse return null;
        const face = self.faceAt(id) orelse unreachable;

        const font = face.metrics;
        // Advance-only lane, no cross-scalar substitution or pair shaping.
        // Do not fall back to .notdef or a legacy prototype glyph.
        if (!req.allow_latin) for (req.text) |c| {
            if (c < 0x20 or c > 0x7e or font.glyphForCodepoint(c) == null) return null;
        };
        const scale = req.font_px / @as(f64, @floatFromInt(font.units_per_em));
        const asc = @as(f64, @floatFromInt(font.ascent)) * scale;
        const desc = @as(f64, @floatFromInt(-@as(i32, font.descent))) * scale;
        const leading = @as(f64, @floatFromInt(font.line_gap)) * scale;
        var out: font_contract.FaceMetrics = .{
            .face_id = id,
            .ascent_64 = fixed(asc),
            .descent_64 = fixed(desc),
            .normal_line_height = @intFromFloat(@ceil(asc + desc + leading)),
            .x_height_64 = if (font.x_height) |metric| fixed(@as(f64, @floatFromInt(metric)) * scale) else null,
            .cap_height_64 = if (font.cap_height) |metric| @intFromFloat(@floor(@as(f64, @floatFromInt(metric)) * scale * 64)) else null,
            .advances_64 = @splat(0),
        };
        if (req.measure_nominal_vertical_ink and !req.allow_latin and (id == 1 or id == 2) and req.text.len <= 256) nominal: {
            var above: u32 = 0;
            var below: u32 = 0;
            for (req.text) |c| {
                const glyph = font.glyphForCodepoint(c) orelse break :nominal;
                const ink = (face.outlines.designBounds(glyph) catch break :nominal) orelse {
                    if (c == ' ') continue;
                    break :nominal;
                };
                above = @max(above, @as(u32, @intFromFloat(@ceil(@max(0, @as(f64, @floatFromInt(ink.y_max)) * scale * 64)))));
                below = @max(below, @as(u32, @intFromFloat(@ceil(@max(0, -@as(f64, @floatFromInt(ink.y_min)) * scale * 64)))));
            }
            out.nominal_vertical_ink = .{ .above = above, .below = below };
        }
        if (self.captured) |fonts| {
            const slot = id - CapturedFonts.first_id;
            if (fonts.inline_band_strut[slot] and req.font_px == 16) out.capture_inline_band_role = .strut;
            if (fonts.inline_band_strut[slot] and req.font_px == 24 and req.weight == 500)
                out.capture_inline_band_role = .strut_24_regular_for_500;
            if (fonts.inline_band_ink[slot] and (req.font_px == 24 or req.font_px == 32)) out.capture_inline_band_role = .ink;
            if (fonts.body_bolder_ink[slot] and req.font_px == 24 and req.weight == 700)
                out.capture_inline_band_role = .bolder_24_authentic_700;
            if (fonts.body_bolder_ink[slot] and req.font_px == 14 and req.weight == 700)
                out.capture_inline_band_role = .badge_14_authentic_700;
        }
        if (id == ahem_face_id) {
            // The SHA-pinned Ahem's ASCII alphanumerics fill their exact
            // advance/ascent/descent cell; a space contributes no ink.
            out.tight_cell_ink = for (req.text) |c| {
                if (c != ' ' and !std.ascii.isAlphanumeric(c)) break false;
            } else true;
        }
        for (&out.advances_64, 0..) |*slot, offset| {
            const c: u8 = @intCast(0x20 + offset);
            if (font.advanceForCodepoint(c)) |advance|
                slot.* = fixed(scale * @as(f64, @floatFromInt(advance)));
        }
        if (id == 1 or id == 2) {
            var above: u32 = 0;
            var below: u32 = 0;
            out.ordinary_cell_ink = for (req.text) |c| {
                if (c == ' ' or c == '\n') continue;
                // Hyphen-minus is not intrinsically safe or unsafe. Use
                // the same shaped-cell and outline bounds witness as the
                // alphabetic neighbors, rather than dropping punctuation.
                if (!std.ascii.isAlphanumeric(c) and c != '-') break false;
                const glyph = font.glyphForCodepoint(c) orelse break false;
                const advance = out.advances_64[c - ' '];
                const bounds = face.outlines.designBounds(glyph) catch break false;
                const ink = bounds orelse break false;
                const px_64 = scale * 64;
                const x_right = @as(f64, @floatFromInt(ink.x_max)) * px_64;
                const y_upper = @as(f64, @floatFromInt(ink.y_max)) * px_64;
                const y_lower = -@as(f64, @floatFromInt(ink.y_min)) * px_64;
                if (ink.x_min < 0 or x_right > @as(f64, @floatFromInt(advance)) or
                    y_upper > @as(f64, @floatFromInt(out.ascent_64)) or
                    y_lower > @as(f64, @floatFromInt(out.descent_64))) break false;
                above = @max(above, @as(u32, @intFromFloat(@ceil(@max(0, y_upper)))));
                below = @max(below, @as(u32, @intFromFloat(@ceil(@max(0, y_lower)))));
            } else true;
            if (out.ordinary_cell_ink) out.ordinary_cell_extents_64 = .{ .above = above, .below = below };
            // A rounded interior glyph advance can be slightly shorter
            // than its outline without spilling out of an entire line.
            // This witness is never a per-cell/wrappable-text certificate.
            if (!out.ordinary_cell_ink and !req.allow_latin) single: {
                const px_64 = scale * 64;
                var pen: u32 = 0;
                var right: f64 = 0;
                var ink_above: u32 = 0;
                var ink_below: u32 = 0;
                for (req.text) |c| {
                    if (c != ' ') {
                        if (!std.ascii.isAlphanumeric(c) and c != '-') break :single;
                        const glyph = font.glyphForCodepoint(c) orelse break :single;
                        const bounds = (face.outlines.designBounds(glyph) catch break :single) orelse break :single;
                        const start = @as(f64, @floatFromInt(pen)) + @as(f64, @floatFromInt(bounds.x_min)) * px_64;
                        if (start < 0) break :single;
                        right = @max(right, @as(f64, @floatFromInt(pen)) + @as(f64, @floatFromInt(bounds.x_max)) * px_64);
                        ink_above = @max(ink_above, @as(u32, @intFromFloat(@ceil(@max(0, @as(f64, @floatFromInt(bounds.y_max)) * px_64)))));
                        ink_below = @max(ink_below, @as(u32, @intFromFloat(@ceil(@max(0, -@as(f64, @floatFromInt(bounds.y_min)) * px_64)))));
                    }
                    const advance = out.advances_64[c - ' '];
                    if (advance == 0) break :single;
                    pen = std.math.add(u32, pen, advance) catch break :single;
                }
                if (right > @as(f64, @floatFromInt(pen))) break :single;
                out.ordinary_single_line_ink = .{ .above = ink_above, .below = ink_below };
            }
        }
        if (req.allow_latin) {
            if (id == ahem_face_id and bindAhemCanonicalPairs(face, req, &out)) return out;
            var storage: [max_latin_clusters]LatinPlacement = undefined;
            const run = switch (self.resolveLatinRun(req, &storage)) {
                .run => |bound| bound,
                .rejected => |why| if (why.reason == .missing_glyph and self.resolvePunctuationFallback(req, face, &out))
                    return out
                else
                    return null,
                else => return null,
            };
            for (run.placements) |glyph| {
                if (out.ordinary_cell_ink) {
                    const byte = req.text[glyph.byte_start];
                    if (byte < 32 or byte > 126 or glyph.byte_end != glyph.byte_start + 1 or
                        glyph.advance_64 != out.advances_64[byte - ' ']) out.ordinary_cell_ink = false;
                }
                if (glyph.byte_end == glyph.byte_start + 1) continue;
                if (out.unicode_count >= out.unicode.len) return null;
                out.unicode[out.unicode_count] = .{
                    .byte_start = glyph.byte_start,
                    .byte_len = @intCast(glyph.byte_end - glyph.byte_start),
                    .glyph_id = glyph.glyph_id,
                    .advance_64 = fixed(scale * @as(f64, @floatFromInt(glyph.advance))),
                };
                out.unicode_count += 1;
            }
        }
        return out;
    }
};

fn registeredWeight(weight: f64, has_bold: bool) ?u32 {
    // Without Bold, heavier requests may require browser synthesis. This
    // advance-only lane has not certified font-synthesis or an equivalent
    // synthetic outline, so it must conservatively refuse those requests.
    if (!has_bold and weight > 500) return null;
    const real = [_]weight_match.Candidate{ .{ .id = 1, .weight = 400 }, .{ .id = 2, .weight = 700 } };
    const choice = weight_match.select(weight, real[0..if (has_bold) @as(usize, 2) else 1]) orelse return null;
    return choice.id;
}

test "register only real static faces and refuse a required unimplemented synthesis" {
    try std.testing.expectEqual(@as(?u32, 1), registeredWeight(500, false));
    try std.testing.expectEqual(@as(?u32, 1), registeredWeight(500, true));
    try std.testing.expectEqual(@as(?u32, 2), registeredWeight(500.125, true));
    try std.testing.expectEqual(@as(?u32, 2), registeredWeight(700, true));
    try std.testing.expectEqual(null, registeredWeight(500.125, false));
    try std.testing.expectEqual(null, registeredWeight(700, false));
}

fn fixed(px: f64) u32 {
    return @intFromFloat(@round(px * 64));
}

fn registeredFace(req: font_contract.FontRequest, has_bold: bool, has_ahem: bool) ?u32 {
    // The pinned local roster contains only explicit real upright faces.
    // Suppressing synthesis may choose the regular face for a heavier
    // requested CSS weight; do not rewrite the CSS/computed weight itself.
    // Native italic/caps rosters use other guarded selection paths.
    const weight_none = if (req.synthesis) |context| context.policy.weight == .none else false;
    if (req.synthesis) |context| if (!context.allowsOnlyUpright() or req.allow_ahem) return null;
    const weight = if (!has_bold and weight_none and std.math.isFinite(req.weight) and req.weight > 500 and req.weight <= 1000)
        @as(f64, 400)
    else
        req.weight;
    // Explicitly chosen mapping for this host profile only; not an OS lookup.
    if (req.family) |stack| {
        if (stack.isDefault()) return registeredWeight(weight, has_bold);
        var earlier_unbound = false;
        var i: usize = 0;
        while (stack.at(i)) |family| : (i += 1) {
            switch (family) {
                .name => |name| {
                    if (std.ascii.eqlIgnoreCase(name, "Noto Sans"))
                        return registeredWeight(weight, has_bold);
                    if (std.ascii.eqlIgnoreCase(name, "Ahem")) {
                        // Do not silently substitute another face for a named
                        // Ahem request, and do not skip a potentially usable
                        // earlier family to get to Ahem.
                        if (!req.allow_ahem or !has_ahem or earlier_unbound or registeredWeight(req.weight, false) == null)
                            return null;
                        return ahem_face_id;
                    }
                },
                .generic => |g| switch (g) {
                    .system_ui, .sans_serif, .ui_sans_serif => return registeredWeight(weight, has_bold),
                    else => {},
                },
            }
            earlier_unbound = true;
        }
        return null;
    }
    return registeredWeight(weight, has_bold);
}
