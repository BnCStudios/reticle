//! Explicit immutable stock reference faces for the scripts-off replay
//! profile. No ambient font discovery, downloaded-face synthesis, or
//! uncontrolled family fallback. The host must own all borrowed bytes.
const std = @import("std");
const metrics = @import("sfnt_metrics.zig");
const outline = @import("sfnt_outline.zig");
const capture = @import("capture_font_registry.zig");
const identity = @import("sfnt_ascii_identity.zig");
const pair = @import("sfnt_pair_position.zig");
const advance = @import("ascii_advance_run.zig");

pub const Slot = advance.Slot;
pub const limit = advance.limit;
const react = @import("react_archive_faces.zig");
const vercel = @import("vercel_archive_faces.zig");
pub const Profile = enum { tailwind, react, vercel };
pub const Id = enum { inter_regular, inter_bold, mono_regular, mono_bold };
pub const hashes: [4][]const u8 = .{
    "a414b48aa577ef2c62ebb135341ddeef33ee26a4f5dc9f787f93c1aab08ebb50",
    "fbe825cbfc749317f57a1433d3905aa9d3f388732fd29b8e8a36f34845e3bc3e",
    "54bf827eb99404e8f430c330ad30f063334f637eba0109b6a18d4f566a8e9dd8",
    "0d3c03d1b667192f91223660a3163325cf83132662fe4d9f7d6e596bf7a995c2",
};
const react_hashes = [4][]const u8{
    "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
    "5883330d94debd992952cd8f0571b225f478c2d797d3f36c7521b0a5c9bde0f2",
    hashes[2],
};
const vercel_hashes = [4][]const u8{
    "9caef765d2e891c10dd73658894f01e660fe0c1c83e0bda7d6edf561d8f623d4",
    "443a4dbd694b6e4689925947b456e0532e10b19c90fa32eb39ea6c2cd9db9ebd",
    react_hashes[2],
    "ddce09ee3483b2d5faf61f0baba8592e76e0ac6dd4ab36683e5334c288bf5eef",
};
pub const Face = struct { sfnt: []const u8, view: capture.StaticFace };
pub const Error = error{ WrongReferenceFace, UnsupportedStockFontStyle, UnsupportedStockFontRun, UnprovedArchiveFontFallback };
fn equal(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn bound(bytes: []const u8, expected: []const u8) bool {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    const encoded = std.fmt.bytesToHex(digest, .lower);
    return std.mem.eql(u8, &encoded, expected);
}

/// Separate proof of request availability, not a list of fallback aliases
/// silently ignored. The only permitted profile is the exact historical
/// Tailwind document plus its two immutable CSS responses, served offline
/// without any webfont bytes. Both engines must use that same closed route.
pub const ArchiveBinding = struct {
    authenticated: bool = false,
    profile: Profile = .tailwind,

    pub fn tailwind(html: []const u8, first: []const u8, second: []const u8, fonts_unserved_in_both: bool) Error!ArchiveBinding {
        if (!fonts_unserved_in_both or
            !bound(html, "f3e1d6ab781c4edf4d2e375f199f577e4885481cc443ccdb7a40fd30ad117275") or
            !bound(first, "c4870da5ca1efe37273ba6a706c47825413c72bc2c9c553623f6f7e56027a40e") or
            !bound(second, "4381b1c970af2bb270f5e22caab62bb88f1c6fe88af3b7f3d8890afee6e21133"))
            return error.UnprovedArchiveFontFallback;
        return .{ .authenticated = true };
    }
    fn vercelArchive(html: []const u8, sheets: []const []const u8) Error!ArchiveBinding {
        if (!bound(html, vercel.document_sha) or sheets.len != vercel.sheet_shas.len)
            return error.UnprovedArchiveFontFallback;
        for (sheets, vercel.sheet_shas) |sheet, digest|
            if (!bound(sheet, digest)) return error.UnprovedArchiveFontFallback;
        return .{ .authenticated = true, .profile = .vercel };
    }

    fn reactArchive(html: []const u8, sheet: []const u8) Error!ArchiveBinding {
        if (!bound(html, "8c7b2b5af57ffa1a660a40b44e04fca442818526017c85353ff3be82f7c0287e") or
            !bound(sheet, "06357322880878857a585dd29a81d8d3d7f32875f39532d903d39557d1c96c45"))
            return error.UnprovedArchiveFontFallback;
        return .{ .authenticated = true, .profile = .react };
    }
};

pub const StockFaces = struct {
    faces: [4]Face,
    profile: Profile,

    pub fn init(bytes: [4][]const u8) !StockFaces {
        return initFor(.tailwind, bytes);
    }

    pub fn initFor(profile: Profile, bytes: [4][]const u8) !StockFaces {
        var out: StockFaces = .{ .faces = undefined, .profile = profile };
        for (&out.faces, bytes, switch (profile) {
            .react => react_hashes,
            .tailwind => hashes,
            .vercel => vercel_hashes,
        }) |*entry, blob, expected| {
            if (!bound(blob, expected)) return error.WrongReferenceFace;
            const driver = try metrics.Font.parse(blob);
            if (driver.ascent <= 0 or driver.descent > 0 or driver.line_gap < 0)
                return error.WrongReferenceFace;
            entry.* = .{ .sfnt = blob, .view = .{ .metrics = driver, .outlines = try outline.OutlineFont.parse(blob) } };
        }
        return out;
    }

    pub fn face(self: *const StockFaces, id: Id) *const Face {
        return &self.faces[@backingInt(id)];
    }

    /// Stock English Linux reference verified separately for these discrete
    /// weights. Optional proved archive alias admission is narrower than
    /// allowing arbitrary missing named font lists or forcing a sans generic.
    pub fn select(stack: anytype, weight: u16, italic: bool, archive: ArchiveBinding) ?Id {
        if (italic) return null;
        const bold = switch (weight) {
            400, 500 => false,
            600, 700 => true,
            else => return null,
        };
        return switch (stack.at(0) orelse return null) {
            .generic => |g| if (g == .monospace) (if (bold) .mono_bold else .mono_regular) else null,
            .name => |first| {
                if (equal(first, "Inter")) return if (bold) .inter_bold else .inter_regular;
                if (equal(first, "DejaVu Sans Mono")) return if (bold) .mono_bold else .mono_regular;
                if (!archive.authenticated or !equal(first, "plexMono") or stack.count != 3) return null;
                switch (stack.at(1).?) {
                    .name => |second| if (!equal(second, "plexMono Fallback")) return null,
                    else => return null,
                }
                switch (stack.at(2).?) {
                    .generic => |last| if (last != .monospace) return null,
                    else => return null,
                }
                return if (bold) .mono_bold else .mono_regular;
            },
        };
    }

    pub fn selectReact(stack: anytype, weight: u16, text: []const u8, archive: ArchiveBinding) ?Id {
        if (!archive.authenticated or archive.profile != .react) return null;
        const slot = react.select(stack, weight, text) orelse return null;
        return @fromBackingInt(slot);
    }

    // Chromium's measured terminal face for this exact unresolved named stack.
    // Do not infer monospace, bold synthesis or generic fallback from the site.
    pub fn selectVercel(stack: anytype, weight: u16, archive: ArchiveBinding) ?Id {
        if (!archive.authenticated or archive.profile != .vercel or stack.count != 2) return null;
        if (weight != 400 and weight != 450 and weight != 500) return null;
        switch (stack.at(0).?) {
            .name => |name| if (!equal(name, "GeistSans")) return null,
            else => return null,
        }
        switch (stack.at(1).?) {
            .name => |name| if (!equal(name, "GeistSans Fallback")) return null,
            else => return null,
        }
        return .inter_regular;
    }

    /// Explicit positive and negative feature requests may use the existing
    /// default shaper only if none of those tags occurs in the selected face.
    /// The actual request, archive binding and regular face are coupled here.
    pub fn positionVercelProvedAbsent(self: *const StockFaces, stack: anytype, weight: u16, archive: *const ArchiveFaces, px: u16, text: []const u8, tags: []const [4]u8, output: []Slot) !u32 {
        if (self.profile != .vercel or !archive.finished()) return error.UnsupportedStockFontStyle;
        const id = selectVercel(stack, weight, archive.binding) orelse return error.UnsupportedStockFontStyle;
        try identity.verifyFeaturesAbsent(self.face(id).sfnt, tags);
        return self.position(id, px, text, output);
    }

    /// Default-feature English, no tracking or font synthesis, one run.
    /// This is data for layout and outline paint, not inferred browser CSS
    /// effects. Candidate glyph runs are held if any substitution is needed.
    pub fn position(self: *const StockFaces, id: Id, px: u16, text: []const u8, output: []Slot) !u32 {
        return self.positionWithFeatures(id, px, text, &.{}, output, null);
    }

    pub fn positionWithFeatures(self: *const StockFaces, id: Id, px: u16, text: []const u8, enabled: []const [4]u8, output: []Slot, replacement: ?[]u16) !u32 {
        return self.positionWithTracking(id, px, text, enabled, 0, output, replacement);
    }

    pub fn positionWithTracking(self: *const StockFaces, id: Id, px: u16, text: []const u8, enabled: []const [4]u8, spacing: f64, output: []Slot, replacement: ?[]u16) !u32 {
        // Spacing across word boundaries requires a separate fragment
        // contract. Only admit a single bounded Latin word; the pinned
        // GSUB/GPOS checks below prove the one-cluster-per-byte mapping.
        if (spacing != 0) {
            if (self.profile != .tailwind or text.len < 2 or text.len > 32 or !std.math.isFinite(spacing) or @abs(spacing) > 2)
                return error.UnsupportedStockFontRun;
            for (text) |byte| if (!std.ascii.isAlphabetic(byte)) return error.UnsupportedStockFontRun;
        }
        if (px < 8 or px > 96 or text.len == 0 or text.len > limit or text.len != output.len)
            return error.UnsupportedStockFontRun;
        const has_latin = for (text) |byte| {
            if (std.ascii.isAlphabetic(byte)) break true;
        } else false;
        if (!has_latin and self.profile == .tailwind) return error.UnsupportedStockFontRun;
        const font = self.face(id);
        var glyphs: [limit]u16 = undefined;
        for (text, 0..) |byte, i| {
            if (byte < ' ' or byte > '~') return error.UnsupportedStockFontRun;
            glyphs[i] = font.view.metrics.glyphForCodepoint(byte) orelse return error.UnsupportedStockFontRun;
        }
        return self.positionMapped(id, px, glyphs[0..text.len], enabled, spacing, output, replacement);
    }

    /// A complete, independently shaped code fragment, including generated
    /// ASCII punctuation. No mixed fonts, tracking, synthetic glyphs, or
    /// implicit feature toggles. Resolve both script candidates before
    /// admitting any metrics, and require no active kern lookups in either.
    pub fn positionMonoWithoutLigatures(self: *const StockFaces, id: Id, px: u16, text: []const u8, enabled: []const [4]u8, output: []Slot) !u32 {
        return self.positionIdentityMono(id, px, text, enabled, output, true, 0);
    }

    /// Stock PRE code with normal optional ligatures. Mark-free true
    /// punctuation/space glyphs are allowed only if both live script
    /// tables prove unchanged identity and no positioning pairs.
    pub fn positionMonoPre(self: *const StockFaces, id: Id, px: u16, text: []const u8, enabled: []const [4]u8, output: []Slot) !u32 {
        return self.positionIdentityMono(id, px, text, enabled, output, false, 0);
    }

    /// A distinct bounded number word, not an expansion of the general
    /// ASCII-with-tracking path. Both live script tables still have to
    /// prove actual substitutions/positioning unchanged in this run.
    pub fn positionTrackedMonoDigits(self: *const StockFaces, id: Id, px: u16, text: []const u8, enabled: []const [4]u8, spacing: f64, output: []Slot) !u32 {
        if (px != 10 or spacing != 1 or text.len != 2 or
            !std.ascii.isDigit(text[0]) or !std.ascii.isDigit(text[1])) return error.UnsupportedStockFontRun;
        return self.positionIdentityMono(id, px, text, enabled, output, false, spacing);
    }

    fn positionIdentityMono(self: *const StockFaces, id: Id, px: u16, text: []const u8, enabled: []const [4]u8, output: []Slot, no_optional_ligatures: bool, spacing: f64) !u32 {
        if (self.profile != .tailwind or id != .mono_regular or px < 8 or px > 96 or
            text.len == 0 or text.len > limit or text.len != output.len or
            !std.mem.eql([4]u8, enabled, &.{ "ss02".*, "zero".* })) return error.UnsupportedStockFontRun;
        const font = self.face(id);
        var glyphs: [limit]u16 = undefined;
        var steps: [limit]advance.Step = undefined;
        for (text, 0..) |byte, i| {
            if (byte < ' ' or byte > '~') return error.UnsupportedStockFontRun;
            const glyph = font.view.metrics.glyphForCodepoint(byte) orelse return error.UnsupportedStockFontRun;
            glyphs[i] = glyph;
            steps[i] = .{
                .hmtx_advance = font.view.metrics.advanceForGlyph(glyph) orelse return error.UnsupportedStockFontRun,
                .gpos_delta = 0,
            };
        }
        const run = glyphs[0..text.len];
        try identity.verifyPinnedStockUnsubstitutedIdentity(font.sfnt, run, enabled, no_optional_ligatures);
        if ((try pair.PairTable.fromPinnedStockMarkFree(font.sfnt, run)).len != 0 or
            (try pair.PairTable.fromDefaultScriptForRun(font.sfnt, run)).len != 0) return error.UnsupportedStockFontRun;
        return advance.positionLocalTracked(steps[0..text.len], font.view.metrics.units_per_em, px, spacing, output);
    }

    /// Exact single command key token on the separately pinned DejaVu
    /// Sans Mono face in the authenticated React stock fallback lane.
    /// Caller still owns the native key's CSS, Unicode publication and clip.
    pub fn positionCommandBadge(self: *const StockFaces, px: u16, source: []const u8) !struct { glyph: u16, advance_64: u32 } {
        if (self.profile != .react or px < 8 or px > 96 or !equal(source, "⌘"))
            return error.UnsupportedStockFontRun;
        const glyph = self.face(.mono_bold).view.metrics.glyphForCodepoint(0x2318) orelse return error.UnsupportedStockFontRun;
        if (glyph == 0) return error.UnsupportedStockFontRun;
        var one: [1]Slot = undefined;
        const width = try self.positionMapped(.mono_bold, px, &.{glyph}, &.{}, 0, &one, null);
        if (width == 0 or one[0].draw_pen_65536 != 0) return error.UnsupportedStockFontRun;
        return .{ .glyph = glyph, .advance_64 = width };
    }

    /// Pinned Tailwind stock font, one complete Latin paint run with no
    /// breaks/fallback. NBSP binds its own supplied font glyph; never
    /// substitute ordinary space or collapse the authored scalar.
    pub fn positionNoBreakSpace(self: *const StockFaces, id: Id, px: u16, text: []const u21, enabled: []const [4]u8, output: []Slot, replacement: []u16) !u32 {
        if (self.profile != .tailwind or px < 8 or px > 96 or text.len < 2 or text.len > limit or
            text.len != output.len or text.len != replacement.len) return error.UnsupportedStockFontRun;
        const font = self.face(id);
        var glyphs: [limit]u16 = undefined;
        var latin = false;
        var nbsp = false;
        for (text, 0..) |cp, j| {
            if (cp == 0x00a0) {
                nbsp = true;
            } else {
                if (cp < ' ' or cp > '~') return error.UnsupportedStockFontRun;
                latin = latin or std.ascii.isAlphabetic(@intCast(cp));
            }
            glyphs[j] = font.view.metrics.glyphForCodepoint(cp) orelse return error.UnsupportedStockFontRun;
        }
        if (!latin or !nbsp) return error.UnsupportedStockFontRun;
        const total = try self.positionMapped(id, px, glyphs[0..text.len], enabled, 0, output, replacement);
        for (text, 0..) |cp, j| if (cp == 0x00a0 and replacement[j] == 0) {
            replacement[j] = glyphs[j];
        };
        return total;
    }

    /// Closed English prose run with the real U+2019 glyph between ASCII
    /// letters. Latin script and feature verification still apply to every
    /// cluster, exactly as for the previously admitted stock ASCII runs.
    pub fn positionLatinApostrophe(self: *const StockFaces, id: Id, px: u16, text: []const u21, enabled: []const [4]u8, output: []Slot, replacement: []u16) !u32 {
        if (self.profile != .tailwind or (id != .inter_regular and id != .inter_bold)) return error.UnsupportedStockFontRun;
        return self.positionLatinApostropheBound(id, px, text, enabled, output, replacement);
    }

    pub fn positionReactArchiveApostrophe(self: *const StockFaces, id: Id, px: u16, text: []const u21, output: []Slot, replacement: []u16) !u32 {
        if (self.profile != .react or id != .inter_regular) return error.UnsupportedStockFontRun;
        return self.positionLatinApostropheBound(id, px, text, &.{}, output, replacement);
    }

    fn positionLatinApostropheBound(self: *const StockFaces, id: Id, px: u16, text: []const u21, enabled: []const [4]u8, output: []Slot, replacement: []u16) !u32 {
        if (px < 8 or px > 96 or
            text.len < 3 or text.len > limit or text.len != output.len or text.len != replacement.len)
            return error.UnsupportedStockFontRun;
        const font = self.face(id);
        var glyphs: [limit]u16 = undefined;
        var quote = false;
        for (text, 0..) |cp, i| {
            if (cp == 0x2019) {
                if (i == 0 or i + 1 == text.len or !asciiLetter(text[i - 1]) or !asciiLetter(text[i + 1]))
                    return error.UnsupportedStockFontRun;
                quote = true;
            } else if (cp < ' ' or cp > '~') return error.UnsupportedStockFontRun;
            glyphs[i] = font.view.metrics.glyphForCodepoint(cp) orelse return error.UnsupportedStockFontRun;
        }
        if (!quote) return error.UnsupportedStockFontRun;
        const width = try self.positionMapped(id, px, glyphs[0..text.len], enabled, 0, output, replacement);
        for (text, 0..) |cp, i| if (cp == 0x2019 and replacement[i] == 0) {
            replacement[i] = glyphs[i];
        };
        return width;
    }

    pub fn positionLatinPeriod(self: *const StockFaces, id: Id, px: u16, enabled: []const [4]u8, output: []Slot, replacement: []u16) !u32 {
        return self.positionLatinNeutralSingleton(id, px, '.', enabled, output, replacement);
    }

    /// An authored ASCII space, period or comma may be its own text fragment
    /// between same-line owners. Both true Latin and DFLT must preserve
    /// identity; no pair or fallback even for a no-outline space.
    pub fn positionLatinNeutralSingleton(self: *const StockFaces, id: Id, px: u16, scalar: u8, enabled: []const [4]u8, output: []Slot, replacement: []u16) !u32 {
        if ((scalar != '.' and scalar != ' ' and scalar != ',') or self.profile != .tailwind or (id != .inter_regular and id != .inter_bold) or px < 8 or px > 96 or
            output.len != 1 or replacement.len != 1 or
            !std.mem.eql([4]u8, enabled, &.{ "cv02".*, "cv03".*, "cv04".*, "cv11".* })) return error.UnsupportedStockFontRun;
        const g = self.face(id).view.metrics.glyphForCodepoint(scalar) orelse return error.UnsupportedStockFontRun;
        try identity.verifyPinnedStockNeutralSingleton(self.face(id).sfnt, g);
        return self.positionMapped(id, px, &.{g}, enabled, 0, output, replacement);
    }

    fn asciiLetter(cp: u21) bool {
        return cp < 128 and std.ascii.isAlphabetic(@intCast(cp));
    }

    fn positionMapped(self: *const StockFaces, id: Id, px: u16, glyphs: []const u16, enabled: []const [4]u8, spacing: f64, output: []Slot, replacement: ?[]u16) !u32 {
        const font = self.face(id);
        var steps: [limit]advance.Step = undefined;
        var shaped: [limit]u16 = undefined;
        if (enabled.len != 0) {
            if (self.profile != .tailwind or replacement == null or replacement.?.len != glyphs.len)
                return error.UnsupportedStockFontRun;
            try identity.applyPinnedStockSingles(font.sfnt, enabled, glyphs, shaped[0..glyphs.len]);
        } else {
            try identity.verifyPinnedStockReference(font.sfnt, glyphs);
            @memcpy(shaped[0..glyphs.len], glyphs);
        }
        const table = try pair.PairTable.fromPinnedStockMarkFree(font.sfnt, shaped[0..glyphs.len]);
        for (shaped[0..glyphs.len], 0..) |glyph, i| steps[i] = .{
            .hmtx_advance = font.view.metrics.advanceForGlyph(glyph) orelse return error.UnsupportedStockFontRun,
            .gpos_delta = if (i + 1 == glyphs.len) 0 else try table.adjustment(glyph, shaped[i + 1]),
        };
        const total = try advance.positionLocalTracked(steps[0..glyphs.len], font.view.metrics.units_per_em, px, spacing, output);
        if (replacement) |ids|
            for (ids, glyphs, shaped[0..glyphs.len]) |*slot, before, after| {
                slot.* = if (before != after) after else 0;
            };
        return total;
    }
};

// Each rule is still parsed under normal CSS root author admission. The
// digest binds all descriptors, including variable ranges and metric
// overrides, to the exact rule witnessed in the no-font-response replay.
const invalidated_faces = [_]struct { descriptor_sha: []const u8, basename: ?[]const u8 }{
    .{ .descriptor_sha = "07d50a5ac532c9ddee708cef1c2c8f76546c6ddc43bca3a39f3744e7bec59550", .basename = "InterVariable-s.p.0r27kd5h06n72.woff2" },
    .{ .descriptor_sha = "cadd6d40c79799849d120e16106d9fbb7ef09ad0ed85a34cb9194dacb7364e99", .basename = "InterVariable_Italic-s.p.0lyls.rsx6v21.woff2" },
    .{ .descriptor_sha = "4c601ac418bd5396dc5fa17311e8de29bb68915277cc2765d58bc83b63183896", .basename = null },
    .{ .descriptor_sha = "13b00e58012160e7903e458b2a62a02b1f4e9d9ec4e91cc069c4f13a600c0b15", .basename = "SourceSansPro_Regular_ttf-s.p.0~_u57fu-gtq..woff2" },
    .{ .descriptor_sha = "e0e2c494530cb249badae8d5609c20aa8da631c86a0f407813153899b515f1b2", .basename = null },
    .{ .descriptor_sha = "6524b2993ba961a8206f439d4f59d8089c71e8d4644f26c3310c6f2a69641b0b", .basename = "IBMPlexMono_Regular-s.p.182ynbf68e-7x.woff2" },
    .{ .descriptor_sha = "4ad271715f820a4d032dd8c57b93af95bfbe00f8631124a186a373aa1c9709c0", .basename = "IBMPlexMono_Italic-s.p.15oe4fv9c-bbx.woff2" },
    .{ .descriptor_sha = "789b51aa92259bfe9fa1e2bc28605aac7ed9501d29a4d8a57b278da7afd40ba4", .basename = "IBMPlexMono_Medium-s.p.1415hm2grr_xe.woff2" },
    .{ .descriptor_sha = "e7d1a96273e4d194f9870594fab6b03fbc9026707ee357910e0424ae0b5324f6", .basename = "IBMPlexMono_MediumItalic-s.p.0i6~4uf_-vfrr.woff2" },
    .{ .descriptor_sha = "58a327bd750e5051b6f4dad35fb1ff88ac4820bfef3f295d3d0d97191af04276", .basename = "IBMPlexMono_SemiBold-s.p.0ruh16q_m63mu.woff2" },
    .{ .descriptor_sha = "876b09639d6ce08ffb7a78818c3d07d4dcbb82b9a8080a4edb47bc3f2495dae6", .basename = "IBMPlexMono_SemiBoldItalic-s.p.0.skgl0kdzuzk.woff2" },
    .{ .descriptor_sha = "8716434aeb8bf62e9c3142f483726f159b15164eaa2b6bc2a802d821c9f4049f", .basename = null },
    .{ .descriptor_sha = "1810eba8bea19bdd8837b292d6a67e1d6a65c3f62c27d214b1db49edbc5ac8df", .basename = "Ubuntu_Mono_bold-s.p.0_c25cd9jck4l.woff2" },
    .{ .descriptor_sha = "692552b8bc23e7a5b676f1c88a87f931f2c9465142a889aab967a02d25092513", .basename = null },
};
const sheet_path = "/_next/static/chunks/0n9_1tq74i09x.css";
const ws = " \t\r\n\x0c";
pub const ArchiveFaces = struct {
    binding: ArchiveBinding = .{},
    proven: u64 = 0,
    profile: Profile = .tailwind,

    pub fn prepare(self: *ArchiveFaces, html: []const u8, sheets: []const []const u8) bool {
        self.* = .{ .profile = self.profile };
        self.binding = switch (self.profile) {
            .tailwind => if (sheets.len == 2) ArchiveBinding.tailwind(html, sheets[0], sheets[1], true) catch return false else return false,
            .vercel => ArchiveBinding.vercelArchive(html, sheets) catch return false,
            .react => if (sheets.len == 1) ArchiveBinding.reactArchive(html, sheets[0]) catch return false else return false,
        };
        return true;
    }

    pub fn admit(self: *ArchiveFaces, rule: []const u8) bool {
        if (!self.binding.authenticated or rule.len > @as(usize, if (self.profile == .vercel) 1024 else 512)) return false;
        const body = std.mem.trim(u8, rule, ws);
        if (self.profile == .react) return self.admitReact(body);
        if (self.profile == .vercel) return self.admitVercel(body);
        const id = for (invalidated_faces, 0..) |row, i| {
            if (bound(body, row.descriptor_sha)) break i;
        } else return false;
        const bit: u64 = @as(u64, 1) << @intCast(id);
        if (self.proven & bit != 0) return false;
        var cursor = std.mem.splitScalar(u8, body, ';');
        const source = source: {
            while (cursor.next()) |declaration| {
                const delim = std.mem.indexOfScalar(u8, declaration, ':') orelse return false;
                if (!equal(std.mem.trim(u8, declaration[0..delim], ws), "src")) continue;
                break :source std.mem.trim(u8, declaration[delim + 1 ..], ws);
            }
            return false;
        };
        if (invalidated_faces[id].basename) |const_name| {
            var resolved: [256]u8 = undefined;
            const route = resolvePinnedRelativeWoff2(sheet_path, source, &resolved) orelse return false;
            const base = route[(std.mem.lastIndexOfScalar(u8, route, '/') orelse return false) + 1 ..];
            if (!std.mem.eql(u8, base, const_name)) return false;
        } else if (!std.mem.eql(u8, source, "local(Arial)")) return false;
        self.proven |= bit;
        return true;
    }

    fn admitReact(self: *ArchiveFaces, body: []const u8) bool {
        const id = for (react.descriptor_hashes, 0..) |expected_sha, i| {
            if (bound(body, expected_sha)) break i;
        } else return false;
        const bit: u64 = @as(u64, 1) << @intCast(id);
        if (self.proven & bit != 0) return false;
        self.proven |= bit;
        return true;
    }

    fn admitVercel(self: *ArchiveFaces, body: []const u8) bool {
        const id = for (vercel.descriptors, 0..) |row, i| {
            if (bound(body, row.sha)) break i;
        } else return false;
        const bit: u64 = @as(u64, 1) << @intCast(id);
        if (self.proven & bit != 0) return false;
        var declarations = std.mem.splitScalar(u8, body, ';');
        while (declarations.next()) |descriptor| {
            if (!std.mem.startsWith(u8, descriptor, "src:")) continue;
            const src = descriptor["src:".len..];
            if (vercel.descriptors[id].basename) |expected_basename| {
                var resolved: [256]u8 = undefined;
                const resolved_path = resolvePinnedRelativeWoff2(vercel.paths[1], src, &resolved) orelse return false;
                const basename = resolved_path[(std.mem.lastIndexOfScalar(u8, resolved_path, '/') orelse return false) + 1 ..];
                if (!std.mem.eql(u8, basename, expected_basename)) return false;
            } else if (!std.mem.eql(u8, src, "local(Arial)")) return false;
            self.proven |= bit;
            return true;
        }
        return false;
    }

    pub fn expected(self: ArchiveFaces) usize {
        return switch (self.profile) {
            .react => react.descriptor_hashes.len,
            .tailwind => invalidated_faces.len,
            .vercel => vercel.descriptors.len,
        };
    }

    pub fn finished(self: ArchiveFaces) bool {
        return self.binding.authenticated and self.proven == ((@as(u64, 1) << @intCast(self.expected())) - 1);
    }
};

/// Exactly non-query, non-encoded and non-redirected sibling media next
/// to the admitted sheet directory. No traversal beyond one parent, no
/// cross-origin or absolute network URL, and no URL fetch authority.
fn resolvePinnedRelativeWoff2(sheet: []const u8, raw: []const u8, out: []u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, raw, "url(../media/") or !std.mem.endsWith(u8, raw, ")format(\"woff2\")"))
        return null;
    const name = raw["url(../media/".len .. raw.len - ")format(\"woff2\")".len];
    if (name.len <= ".woff2".len or !std.mem.endsWith(u8, name, ".woff2")) return null;
    for (name) |byte| if (!(std.ascii.isAlphanumeric(byte) or
        std.mem.indexOfScalar(u8, "._~-", byte) != null)) return null;
    const last = std.mem.lastIndexOfScalar(u8, sheet, '/') orelse return null;
    const parent = std.mem.lastIndexOfScalar(u8, sheet[0..last], '/') orelse return null;
    return std.fmt.bufPrint(out, "{s}/media/{s}", .{ sheet[0..parent], name }) catch null;
}

test "relative font binding never resolves an unknown scheme, escape, query or traversal" {
    var out: [256]u8 = undefined;
    try std.testing.expectEqualStrings("/_next/static/media/a.woff2", resolvePinnedRelativeWoff2(sheet_path, "url(../media/a.woff2)format(\"woff2\")", &out).?);
    for ([_][]const u8{
        "url(https://remote.example/font.woff2)format(\"woff2\")",
        "url(../media/../escape.woff2)format(\"woff2\")",
        "url(../media/%5c.woff2)format(\"woff2\")",
        "url(../media/a.woff2?x=unknown)format(\"woff2\")",
        "url(../media/a.woff2)format(\"woff2\"),local(Inter)",
    }) |raw| try std.testing.expectEqual(null, resolvePinnedRelativeWoff2(sheet_path, raw, &out));
}
