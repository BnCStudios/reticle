//! Offset-preserving projections on a caller-owned mutable copy of CSS.
//! The document host decides whether each proof is applicable. A refusal
//! invalidates the scratch copy; the original response is never mutated.
const std = @import("std");
const cascade = @import("cascade");
const css_spaces = @import("intake_tokens.zig").spaces;
const isAny = @import("intake_tokens.zig").isAny;

fn scrollKeyword(raw: []const u8) bool {
    return isAny(raw, &.{ "auto", "smooth", "initial", "inherit", "unset", "revert", "revert-layer" });
}

pub fn fixedScrollKeyPresent(source: []const u8) bool {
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
pub fn projectFixedScrollBody(body: []u8) !usize {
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

pub fn projectFixedScrollSheet(sheet: []u8) !usize {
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

pub fn certifyStaticCursorBody(body: []const u8) !usize {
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

pub fn certifyStaticCursorSheet(sheet: []const u8) !usize {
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
    rejected_base_appearance: usize = 0,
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

/// Stock 158 rejects this experimental value for both registered
/// spellings. It does *not* reject base-select. Never rewrite a custom
/// property, variable, escaped ident or invalid priority suffix.
pub fn rejectedBaseAppearance(key: []const u8, raw: []const u8) bool {
    if (!isAny(key, &.{ "appearance", "-webkit-appearance" })) return false;
    const plain = if (cascade.declarationImportantAt(raw) catch return false) |bang| split: {
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, raw[bang + 1 ..], css_spaces), "important")) return false;
        break :split raw[0..bang];
    } else raw;
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, plain, css_spaces), "base");
}

pub fn mayHaveBaseAppearance(raw: []const u8) bool {
    return std.ascii.findIgnoreCase(raw, "appearance") != null and std.ascii.findIgnoreCase(raw, "base") != null;
}

pub fn projectStockAppearanceBody(body: []u8) !usize {
    var removed: usize = 0;
    var rest = body;
    while (rest.len != 0) {
        const end = try cascade.declarationEnd(rest);
        const raw = rest[0..end];
        rest = if (end < rest.len) rest[end + 1 ..] else rest[rest.len..];
        const colon = std.mem.indexOfScalar(u8, raw, ':') orelse continue;
        if (!rejectedBaseAppearance(std.mem.trim(u8, raw[0..colon], css_spaces), raw[colon + 1 ..])) continue;
        @memset(raw, ' ');
        removed += 1;
    }
    return removed;
}

// Chromium's verified stock Linux CSSOM has no property by this
// spelling. Only the observed, known structured value at this fixed
// layer may disappear; this does not affect the portable parser.
pub fn projectStockTouchCalloutBody(body: []u8) !usize {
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

pub fn projectQuietPaintMetadataSheetWithSelection(sheet: []u8, selection_paint_absent: bool) !QuietMetadata {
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

pub fn projectStockInitialSheetFor(sheet: []u8, fixed_capture: bool, retain_transitions: bool) !StockInitialProjection {
    if (!mayHaveBaseAppearance(sheet) and !stock_css_compat.mayContain(sheet, .legacy_scroll_physics) and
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
            if (rejectedBaseAppearance(key, value)) {
                count.rejected_base_appearance += 1;
            } else if (unregistered == .legacy_scroll_physics) {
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
                // Pinned Linux Chromium registers these values separately
                // but provides identical stock text raster for both. This
                // is fixed-frame paint evidence, not CSSOM or macOS support;
                // other values, custom tokens and priority stay untouched.
                if (!std.ascii.eqlIgnoreCase(value, "antialiased") and !std.ascii.eqlIgnoreCase(value, "auto")) continue;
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

pub fn mayHaveQuietMetadata(part: []const u8, selection_paint_absent: bool) bool {
    return std.ascii.findIgnoreCase(part, "transition") != null or
        std.ascii.findIgnoreCase(part, "-webkit-sticky") != null or
        stock_css_compat.mayContain(part, .legacy_scroll_physics) or
        stock_css_compat.mayContain(part, .legacy_gecko_appearance) or
        stock_css_compat.mayContain(part, .legacy_gecko_selection) or
        (selection_paint_absent and std.ascii.findIgnoreCase(part, "user-select") != null);
}

test "fixed-offset projection never touches nested tokens or other properties" {
    var source = " p {--token:';scroll-behavior:bad;';scroll-BEHAVIOR:AuTo ! IMPORTANT;color:red}".*;
    try std.testing.expectEqual(@as(usize, 1), try projectFixedScrollSheet(&source));
    try std.testing.expect(std.mem.indexOf(u8, &source, "--token:';scroll-behavior:bad;'") != null);
    try std.testing.expect(std.mem.indexOf(u8, &source, "color:red") != null);
    try std.testing.expect(std.mem.indexOf(u8, &source, "scroll-BEHAVIOR") == null);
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
    const inherited = "pre{-webkit-font-smoothing:AUTO;font-family:monospace}a{-webkit-font-smoothing:auto!important}b{-webkit-font-smoothing:var(--ink)}";
    var inherited_copy = inherited.*;
    try std.testing.expectEqual(@as(usize, 1), (try projectStockInitialSheet(&inherited_copy, true)).linux_webkit_smoothing);
    try std.testing.expect(std.mem.indexOf(u8, &inherited_copy, "-webkit-font-smoothing:AUTO") == null);
    for ([_][]const u8{ "font-family:monospace", "-webkit-font-smoothing:auto!important", "-webkit-font-smoothing:var(--ink)" }) |value|
        try std.testing.expect(std.mem.indexOf(u8, &inherited_copy, value) != null);
    var ordinary_auto = inherited.*;
    try std.testing.expectEqual(@as(usize, 0), (try projectStockInitialSheet(&ordinary_auto, false)).linux_webkit_smoothing);
    try std.testing.expectEqualStrings(inherited, &ordinary_auto);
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

test "quiet linked transition projection is length-preserving and does not hide live timeline metadata" {
    const source = "div{transition:color .15s ease-in-out;transition-delay:1s;animation-timeline:scroll();transition-duration:var(--clock);color:red}";
    var css = source[0..].*;
    try std.testing.expectEqual(@as(usize, 2), (try projectQuietPaintMetadataSheet(&css)).transitions);
    for ([_][]const u8{ "animation-timeline:scroll()", "transition-duration:var(--clock)", "color:red" }) |kept| {
        const at = std.mem.indexOf(u8, source, kept).?;
        try std.testing.expectEqualStrings(kept, css[at..][0..kept.len]);
    }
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

test "source controls stock base rejection retains authored fallbacks in place" {
    const declarations = "appearance:none; APPEARANCE: baSE !important;-webkit-appearance:base;appearance:var(--k);--appearance:base;appearance:base-select";
    var inline_copy = declarations.*;
    try std.testing.expectEqual(@as(usize, 2), try projectStockAppearanceBody(&inline_copy));
    const raw = "button{" ++ declarations ++ "}";
    var sheet = raw.*;
    try std.testing.expectEqual(@as(usize, 2), (try projectStockInitialSheet(&sheet, false)).rejected_base_appearance);
    try std.testing.expectEqualStrings(&inline_copy, sheet[7 .. sheet.len - 1]);
    try std.testing.expect(std.mem.startsWith(u8, &inline_copy, "appearance:none;"));
    try std.testing.expect(std.mem.endsWith(u8, &inline_copy, ";appearance:var(--k);--appearance:base;appearance:base-select"));
    for ([_][]const u8{ "base!importantx", "base-select", "base extra", "var(--a,base)", "base/**/" }) |v|
        try std.testing.expect(!rejectedBaseAppearance("appearance", v));
}
