//! Declaration evidence shared by @supports and @import supports().
//! A deferred query does not imply that a live declaration is renderable.
const std = @import("std");
const cascade = @import("cascade");
const css_spaces = @import("intake_tokens.zig").spaces;
const isAny = @import("intake_tokens.zig").isAny;

const viewport_media = @import("media.zig");

pub fn checker(runtime: viewport_media.ReferenceRuntime) viewport_media.CertifiedDeclarationSupport {
    return if (runtime == .chromium_158_linux_headless_stock) certifiedStockChromiumDeclarationSupport else certifiedDeclarationSupport;
}

pub fn certifiedDeclarationSupport(raw: []const u8) viewport_media.FeatureState {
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

pub fn certifiedStockChromiumDeclarationSupport(raw: []const u8) viewport_media.FeatureState {
    if (std.mem.indexOfScalar(u8, raw, ':')) |colon| {
        const property = std.mem.trim(u8, raw[0..colon], css_spaces);
        if (isAny(property, &.{ "-moz-tab-size", "-o-tab-size", "-moz-column-gap", "-ms-user-select" })) return .rejected;
        if (@import("fixed_style_projection.zig").rejectedBaseAppearance(property, raw[colon + 1 ..])) return .rejected;
        if (@import("stock_font_support.zig").rejects(property, raw[colon + 1 ..])) return .rejected;
    }
    if (cascade.deferredComparisonQuery(raw)) return .supported;
    return certifiedDeclarationSupport(raw);
}

pub fn legacySupportsDeclaration(raw: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, raw, ':') orelse return false;
    const key = std.mem.trim(u8, raw[0..colon], css_spaces);
    const value = std.mem.trim(u8, raw[colon + 1 ..], css_spaces);
    // This site-facing query uses the actual profile capability, not just
    // accepting a value that the legacy renderer would have to refuse.
    if (isAny(key, &.{ "flex-direction", "flex-wrap", "flex-flow", "row-gap", "column-gap", "gap", "justify-content", "align-items" }) or
        (std.ascii.eqlIgnoreCase(key, "display") and (std.ascii.findIgnoreCase(value, "flex") != null or std.ascii.findIgnoreCase(value, "grid") != null)) or
        std.ascii.startsWithIgnoreCase(key, "grid-")) return false;
    return cascade.supportsDeclaration(raw);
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

test "source controls stock supports keeps base distinct from base-select" {
    const stock = checker(.chromium_158_linux_headless_stock);
    try std.testing.expect(stock("appearance: base") == .rejected);
    try std.testing.expect(stock("-WEBKIT-APPEARANCE: BASE") == .rejected);
    try std.testing.expect(stock("appearance: none") == .supported);
    try std.testing.expect(stock("appearance: base-select") != .rejected);
}
