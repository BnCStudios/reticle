const std = @import("std");
const keyframes = @import("keyframes.zig");
const numeric = @import("media_numeric.zig");

const Error = error{UnsupportedMedia};
const QueryError = Error || error{ InvalidMediaQuery, IndeterminateMediaFeature };
pub const MotionPreference = enum { no_preference, reduce };
pub const ColorPreference = enum { light, dark };
const spaces = " \t\r\n\x0c";

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, spaces);
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn word(rest: *[]const u8) []const u8 {
    var end: usize = 0;
    while (end < rest.len and (std.ascii.isAlphabetic(rest.*[end]) or rest.*[end] == '-')) : (end += 1) {}
    const token = rest.*[0..end];
    rest.* = trim(rest.*[end..]);
    return token;
}

/// Media conditions use the profile's initial font settings, never the
/// document's author-provided root or element font size.
const initial_font_px: f64 = 16;

fn lengthPx(raw: []const u8) Error!f64 {
    return numeric.resolve(raw, .length, initial_font_px);
}

fn ratioSlash(raw: []const u8) ?usize {
    var depth: usize = 0;
    for (raw, 0..) |c, i| switch (c) {
        '(' => depth += 1,
        ')' => if (depth == 0) return null else {
            depth -= 1;
        },
        '/' => if (depth == 0) return i,
        else => {},
    };
    return null;
}

const Comparator = enum {
    lt,
    le,
    eq,
    ge,
    gt,

    fn holds(op: Comparator, a: f64, b: f64) bool {
        return switch (op) {
            .lt => a < b,
            .le => a <= b,
            .eq => a == b,
            .ge => a >= b,
            .gt => a > b,
        };
    }

    fn ascending(op: Comparator) bool {
        return op == .lt or op == .le;
    }
};

const Comparison = struct { left: []const u8, op: Comparator, right: []const u8 };

fn splitComparison(raw: []const u8) ?Comparison {
    const i = std.mem.indexOfAny(u8, raw, "<=>") orelse return null;
    const equal = i + 1 < raw.len and raw[i + 1] == '=' and raw[i] != '=';
    const op: Comparator = switch (raw[i]) {
        '<' => if (equal) .le else .lt,
        '>' => if (equal) .ge else .gt,
        '=' => .eq,
        else => unreachable,
    };
    return .{ .left = trim(raw[0..i]), .op = op, .right = trim(raw[i + 1 + @intFromBool(equal) ..]) };
}

fn integerValue(raw: []const u8) Error!f64 {
    const n = try numeric.resolve(raw, .number, initial_font_px);
    if (std.ascii.startsWithIgnoreCase(raw, "calc(") or std.ascii.startsWithIgnoreCase(raw, "sign(")) return @floor(n + 0.5);
    const digits = if (raw[0] == '+' or raw[0] == '-') raw[1..] else raw;
    for (digits) |c| if (!std.ascii.isDigit(c)) return error.UnsupportedMedia;
    return n;
}

const RangeFeature = enum {
    width,
    height,
    aspect_ratio,
    resolution,
    color,
    monochrome,
    color_index,

    fn parse(raw: []const u8) ?RangeFeature {
        if (eq(raw, "width") or eq(raw, "device-width")) return .width;
        if (eq(raw, "height") or eq(raw, "device-height")) return .height;
        if (eq(raw, "aspect-ratio") or eq(raw, "device-aspect-ratio")) return .aspect_ratio;
        if (eq(raw, "resolution")) return .resolution;
        if (eq(raw, "color")) return .color;
        if (eq(raw, "monochrome")) return .monochrome;
        if (eq(raw, "color-index")) return .color_index;
        return null;
    }

    fn compare(self: RangeFeature, op: Comparator, viewport_on_left: bool, raw: []const u8, width: u32, height: u32, dpr: f64) Error!bool {
        const w: f64 = @floatFromInt(width);
        const h: f64 = @floatFromInt(height);
        const actual, const expected = switch (self) {
            .width => .{ w, try lengthPx(raw) },
            .height => .{ h, try lengthPx(raw) },
            .resolution => .{ dpr, try numeric.resolve(raw, .resolution, initial_font_px) },
            .color, .monochrome, .color_index => .{ if (self == .color) @as(f64, 8) else @as(f64, 0), try integerValue(raw) },
            .aspect_ratio => b: {
                const slash = ratioSlash(raw);
                const numerator = try numeric.resolve(if (slash) |i| trim(raw[0..i]) else raw, .number, initial_font_px);
                const denominator = if (slash) |i| try numeric.resolve(trim(raw[i + 1 ..]), .number, initial_font_px) else 1;
                if (numerator < 0 or denominator < 0) return error.UnsupportedMedia;
                if (height == 0 or denominator == 0) break :b .{
                    if (height == 0) std.math.inf(f64) else w / h,
                    if (denominator == 0) std.math.inf(f64) else numerator / denominator,
                };
                break :b .{ w * denominator, h * numerator };
            },
        };
        return if (viewport_on_left) op.holds(actual, expected) else op.holds(expected, actual);
    }
};

fn range(raw: []const u8, width: u32, height: u32, dpr: f64) Error!bool {
    const first = splitComparison(raw) orelse return switch (RangeFeature.parse(trim(raw)) orelse return error.UnsupportedMedia) {
        .width => width != 0,
        .aspect_ratio => width != 0 or height == 0,
        .resolution, .color => true,
        .monochrome, .color_index => false,
        .height => height != 0,
    };
    if (splitComparison(first.right)) |second| {
        if (first.op == .eq or second.op == .eq or first.op.ascending() != second.op.ascending())
            return error.UnsupportedMedia;
        const axis = RangeFeature.parse(second.left) orelse return error.UnsupportedMedia;
        const lower = try axis.compare(first.op, false, first.left, width, height, dpr);
        const upper = try axis.compare(second.op, true, second.right, width, height, dpr);
        return lower and upper;
    }
    if (RangeFeature.parse(first.left)) |axis| return axis.compare(first.op, true, first.right, width, height, dpr);
    if (RangeFeature.parse(first.right)) |axis| return axis.compare(first.op, false, first.left, width, height, dpr);
    return error.UnsupportedMedia;
}

// The snapshot paints authors' colors (including ordinary light/dark
// system colors). There is no OS high-contrast palette override. Keep this
// separate from preferred color scheme and from pointer/input state.
const ForcedColors = enum { none, active };
const snapshot_forced_colors: ForcedColors = .none;

// Main render path is the pinned desktop capture profile. A pointer being
// outside the viewport only affects matching :hover selectors, never input
// capability media queries. The separate touch profile here models the
// measured standalone Chromium emulation, not arbitrary mixed hardware.
const InteractionProfile = enum { desktop_mouse, emulated_touch };
const PointerCapability = enum { none, coarse, fine };
const HoverCapability = enum { none, hover };

const InteractionFeature = enum {
    hover,
    any_hover,
    pointer,
    any_pointer,

    fn parse(raw: []const u8) ?InteractionFeature {
        if (eq(raw, "hover")) return .hover;
        if (eq(raw, "any-hover")) return .any_hover;
        if (eq(raw, "pointer")) return .pointer;
        if (eq(raw, "any-pointer")) return .any_pointer;
        return null;
    }

    fn matches(self: InteractionFeature, interaction: InteractionProfile, value: ?[]const u8) QueryError!bool {
        // Each proved profile has one input mechanism. Do not infer the
        // union of capabilities for unmodeled mixed hardware.
        switch (self) {
            .hover, .any_hover => {
                const actual: HoverCapability = if (interaction == .desktop_mouse) .hover else .none;
                const token = value orelse return actual != .none;
                if (eq(token, "none")) return actual == .none;
                if (eq(token, "hover")) return actual == .hover;
            },
            .pointer, .any_pointer => {
                const actual: PointerCapability = if (interaction == .desktop_mouse) .fine else .coarse;
                const token = value orelse return actual != .none;
                if (eq(token, "none")) return actual == .none;
                if (eq(token, "coarse")) return actual == .coarse;
                if (eq(token, "fine")) return actual == .fine;
            },
        }
        const token = value orelse unreachable;
        if (std.mem.indexOf(u8, token, "/*") != null or std.mem.indexOfScalar(u8, token, '\\') != null)
            return error.UnsupportedMedia;
        return error.IndeterminateMediaFeature;
    }
};

fn feature(body: []const u8, env: QueryEnvironment) QueryError!bool {
    const width, const height = .{ env.width, env.height };
    const motion, const scheme = .{ env.motion, env.scheme };
    const colon = std.mem.indexOfScalar(u8, body, ':') orelse {
        if (InteractionFeature.parse(trim(body))) |input| return input.matches(env.interaction, null);
        if (eq(trim(body), "prefers-contrast")) return stockContrast(env, null);
        if (eq(trim(body), "inverted-colors")) return stockInvertedColors(env, null);
        if (eq(trim(body), "scripting")) return scriptingMedia(env, null);
        if (eq(trim(body), "forced-colors")) return env.forced_colors != .none;
        if (eq(trim(body), "prefers-reduced-motion")) return motion == .reduce;
        // Both currently defined schemes are nonzero in boolean context.
        if (eq(trim(body), "prefers-color-scheme") or eq(trim(body), "color-gamut") or eq(trim(body), "orientation")) return true;
        if (eq(trim(body), "grid")) return false;
        return range(body, width, height, env.dpr);
    };
    const key = trim(body[0..colon]);
    const value = trim(body[colon + 1 ..]);
    if (InteractionFeature.parse(key)) |input| return input.matches(env.interaction, value);
    if (eq(key, "prefers-contrast")) return stockContrast(env, value);
    if (eq(key, "inverted-colors")) return stockInvertedColors(env, value);
    if (eq(key, "scripting")) return scriptingMedia(env, value);
    if (eq(key, "forced-colors")) {
        if (eq(value, "none")) return env.forced_colors == .none;
        if (eq(value, "active")) return env.forced_colors == .active;
        if (std.mem.indexOf(u8, value, "/*") != null or std.mem.indexOfScalar(u8, value, '\\') != null)
            return error.UnsupportedMedia;
        // General-enclosed expressions (including unknown values of a
        // known feature) remain unknown even under 'not'.
        return error.IndeterminateMediaFeature;
    }
    if (eq(key, "prefers-reduced-motion")) {
        if (eq(value, "reduce")) return motion == .reduce;
        if (eq(value, "no-preference")) return motion == .no_preference;
        return error.UnsupportedMedia;
    }
    if (eq(key, "prefers-color-scheme")) {
        if (eq(value, "light")) return scheme == .light;
        if (eq(value, "dark")) return scheme == .dark;
        return error.UnsupportedMedia;
    }
    if (eq(key, "orientation")) {
        if (eq(value, "portrait")) return height >= width;
        if (eq(value, "landscape")) return width > height;
        return error.UnsupportedMedia;
    }
    if (eq(key, "grid")) {
        const v = try integerValue(value);
        // The view presents a bitmap, not a grid device. Other integers
        // do not match either valid value of this discrete feature.
        return v == 0;
    }
    if (eq(key, "color-gamut")) {
        if (eq(value, "srgb")) return true;
        if (eq(value, "p3") or eq(value, "rec2020")) return false;
        return error.IndeterminateMediaFeature;
    }
    const op: Comparator, const name = if (std.ascii.startsWithIgnoreCase(key, "min-"))
        .{ .ge, key[4..] }
    else if (std.ascii.startsWithIgnoreCase(key, "max-"))
        .{ .le, key[4..] }
    else
        .{ .eq, key };
    const axis = RangeFeature.parse(name) orelse return error.UnsupportedMedia;
    return axis.compare(op, true, value, width, height, env.dpr);
}

fn scriptingMedia(env: QueryEnvironment, value: ?[]const u8) QueryError!bool {
    if (!env.scripts_off or env.reference_runtime != .chromium_158_linux_headless_stock) return error.UnsupportedMedia;
    const val = value orelse return false;
    if (eq(val, "none")) return true;
    if (eq(val, "enabled") or eq(val, "initial-only")) return false;
    if (std.mem.indexOf(u8, val, "/*") != null or std.mem.indexOfScalar(u8, val, 0x5c) != null)
        return error.UnsupportedMedia;
    return error.IndeterminateMediaFeature;
}

fn stockInvertedColors(env: QueryEnvironment, value: ?[]const u8) QueryError!bool {
    // Pinned Chromium does not expose this media feature, including
    // inverted-colors:none. Negation must preserve the unknown value.
    if (env.reference_runtime != .chromium_158_linux_headless_stock) return error.UnsupportedMedia;
    if (value) |val| {
        if (std.mem.indexOf(u8, val, "/*") != null or std.mem.indexOfScalar(u8, val, 0x5c) != null)
            return error.UnsupportedMedia;
    }
    return error.IndeterminateMediaFeature;
}

fn stockContrast(env: QueryEnvironment, token: ?[]const u8) QueryError!bool {
    // Only the measured ordinary, unforced desktop capture has a modeled
    // contrast preference. A different runtime must not inherit this result.
    if (env.reference_runtime != .chromium_158_linux_headless_stock or env.forced_colors != .none)
        return error.UnsupportedMedia;
    const value = token orelse return false;
    if (eq(value, "no-preference")) return true;
    if (eq(value, "more") or eq(value, "less") or eq(value, "custom")) return false;
    if (std.mem.indexOf(u8, value, "/*") != null or std.mem.indexOfScalar(u8, value, '\\') != null)
        return error.UnsupportedMedia;
    return error.IndeterminateMediaFeature;
}

const QueryEnvironment = struct {
    dpr: f64 = 1,
    html_source: bool = false,
    width: u32,
    height: u32,
    motion: MotionPreference,
    scheme: ColorPreference,
    forced_colors: ForcedColors = snapshot_forced_colors,
    reference_runtime: ReferenceRuntime = .unspecified,
    interaction: InteractionProfile = .desktop_mouse,
    scripts_off: bool = false,
};

fn conditionTerm(rest: *[]const u8, env: QueryEnvironment, depth: usize) QueryError!FeatureState {
    if (depth >= 8) return error.UnsupportedMedia;
    if (rest.len == 0 or rest.*[0] != '(') return error.InvalidMediaQuery;
    var level: usize = 1;
    var i: usize = 1;
    while (i < rest.len) : (i += 1) {
        switch (rest.*[i]) {
            '(' => {
                level += 1;
                if (level + depth > 8) return error.UnsupportedMedia;
            },
            ')' => {
                level -= 1;
                if (level == 0) break;
            },
            else => {},
        }
    }
    if (level != 0) return error.UnsupportedMedia;
    const inner = trim(rest.*[1..i]);
    rest.* = trim(rest.*[i + 1 ..]);
    if (inner.len == 0) return error.InvalidMediaQuery;
    var prefix = inner;
    if (inner[0] == '(' or takeWord(&prefix, "not")) return condition(inner, env, depth + 1, true);
    // A bracketed component with no potential feature syntax is
    // general-enclosed and stays unknown even when its query is negated.
    if (env.html_source and std.mem.indexOfAny(u8, inner, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-:<=>(") == null)
        return .unproven;
    const value = feature(inner, env) catch |err| switch (err) {
        error.IndeterminateMediaFeature => return .unproven,
        else => return err,
    };
    return FeatureState.resolved(value);
}

fn condition(raw: []const u8, env: QueryEnvironment, depth: usize, permit_or: bool) QueryError!FeatureState {
    var rest = trim(raw);
    const negate = takeWord(&rest, "not");
    const first = try conditionTerm(&rest, env, depth);
    if (negate) {
        if (rest.len != 0) return error.InvalidMediaQuery;
        return first.negate();
    }
    if (rest.len == 0) return first;
    const conjunction = takeWord(&rest, "and");
    if (!conjunction and (!permit_or or !takeWord(&rest, "or"))) return error.InvalidMediaQuery;
    var result = first;
    while (true) {
        const next = try conditionTerm(&rest, env, depth);
        result = result.combine(next, conjunction);
        if (rest.len == 0) return result;
        if (!takeWord(&rest, if (conjunction) "and" else "or")) return error.InvalidMediaQuery;
    }
}

fn mediaType(rest: *[]const u8) []const u8 {
    const raw = rest.*;
    if (raw.len == 0) return "";
    var len: usize = 0;
    if (raw[len] == '-') len += 1;
    if (len == raw.len or !(std.ascii.isAlphabetic(raw[len]) or raw[len] == '_' or raw[len] == '-')) return "";
    len += 1;
    while (len < raw.len and (std.ascii.isAlphanumeric(raw[len]) or raw[len] == '-' or raw[len] == '_')) len += 1;
    rest.* = trim(raw[len..]);
    return raw[0..len];
}

fn query(raw: []const u8, env: QueryEnvironment) QueryError!FeatureState {
    var rest = trim(raw);
    if (rest.len == 0) return error.InvalidMediaQuery;
    if (rest[0] == '(') return condition(rest, env, 0, true);
    const negate = takeWord(&rest, "not");
    if (negate and rest.len > 0 and rest[0] == '(') return condition(raw, env, 0, true);
    if (!negate) _ = takeWord(&rest, "only");
    const kind = mediaType(&rest);
    if (kind.len == 0 or eq(kind, "and") or eq(kind, "or") or eq(kind, "not") or eq(kind, "only") or eq(kind, "layer"))
        return error.InvalidMediaQuery;
    // The fixed medium is screen. Other valid identifiers do not match,
    // including obsolete types and names this profile has never encountered.
    const type_matches = eq(kind, "all") or eq(kind, "screen");
    const matches_features = if (rest.len == 0) FeatureState.supported else b: {
        if (!takeWord(&rest, "and")) return error.InvalidMediaQuery;
        break :b try condition(rest, env, 0, false);
    };
    const state = FeatureState.resolved(type_matches).combine(matches_features, true);
    return if (negate) state.negate() else state;
}

/// Screen projection for bounded media attributes. Unsupported grammar is explicit.
/// This does not parse @media rules inside CSS stylesheets.
pub fn matches(raw: []const u8, width: u32, height: u32) Error!bool {
    return matchesWithMotion(raw, width, height, .no_preference);
}

pub fn matchesWithMotion(raw: []const u8, width: u32, height: u32, motion: MotionPreference) Error!bool {
    return matchesWithPreferences(raw, width, height, motion, .light);
}

pub fn matchesWithPreferences(raw: []const u8, width: u32, height: u32, motion: MotionPreference, scheme: ColorPreference) Error!bool {
    return matchesWithReference(raw, width, height, motion, scheme, .unspecified);
}

pub fn matchesWithReference(raw: []const u8, width: u32, height: u32, motion: MotionPreference, scheme: ColorPreference, runtime: ReferenceRuntime) Error!bool {
    return queryList(raw, .{ .width = width, .height = height, .motion = motion, .scheme = scheme, .reference_runtime = runtime }, false);
}

/// HTML picture-media projection uses standard invalid-branch recovery,
/// but holds unsupported evaluators instead of silently picking another
/// source. Do not feed arbitrary CSS's potentially nested query separators
/// into the legacy bounded attribute splitter.
pub fn matchesHtmlSource(raw: []const u8, width: u32, height: u32, dpr: f32) Error!bool {
    return matchesHtmlSourceWithColor(raw, width, height, dpr, .light);
}

pub fn matchesHtmlSourceWithColor(raw: []const u8, width: u32, height: u32, dpr: f32, scheme: ColorPreference) Error!bool {
    if (raw.len > 1024 or std.mem.indexOfAny(u8, raw, "'\"\\") != null or std.mem.indexOf(u8, raw, "/*") != null)
        return error.UnsupportedMedia;
    var depth: usize = 0;
    for (raw) |c| switch (c) {
        '(' => depth += 1,
        ')' => {
            if (depth != 0) depth -= 1;
        },
        ',' => if (depth != 0) return error.UnsupportedMedia,
        else => {},
    };
    if (depth != 0) return error.UnsupportedMedia;
    return queryList(raw, .{ .width = width, .height = height, .dpr = dpr, .motion = .no_preference, .scheme = scheme, .html_source = true }, true);
}

fn queryList(raw: []const u8, env: QueryEnvironment, recover_invalid: bool) Error!bool {
    if (trim(raw).len == 0) return true;
    var choices = std.mem.splitScalar(u8, raw, ',');
    var active = false;
    while (choices.next()) |part| {
        const current = query(part, env) catch |err| switch (err) {
            error.InvalidMediaQuery => if (recover_invalid) continue else return error.UnsupportedMedia,
            else => return error.UnsupportedMedia,
        };
        // Media Queries' genuinely indeterminate term is non-matching;
        // not (unknown) cannot turn it into true.
        active = active or current == .supported;
    }
    return active;
}

test "attributes resolve screen, inclusive viewport bounds, and orientation" {
    try std.testing.expect(try matches(" sCrEeN AND (min-width: 640px) and (max-width:640PX)", 640, 480));
    try std.testing.expect(!try matches("(min-width:641px)", 640, 480));
    try std.testing.expect(try matches("(orientation:portrait)", 640, 640));
    try std.testing.expect(!try matches("(orientation:landscape)", 640, 640));
    try std.testing.expect(try matches("print, (width:640px) and (min-height:480px)", 640, 480));
    try std.testing.expect(!try matches("print and (max-height:480px)", 640, 480));
    try std.testing.expectError(error.UnsupportedMedia, matches("screen, (min-width:3ch)", 640, 480));
    try std.testing.expectError(error.UnsupportedMedia, matches("print and (orientation:unknown)", 640, 480));
    try std.testing.expectError(error.UnsupportedMedia, matches("screen and", 640, 480));
}

const layer = @import("layer_plan.zig");
pub const CaptureFaceSink = @import("browser_font_contract").CaptureFaceSink;
/// Optional only in a fixed scripts-off capture whose host has the full
/// immutable element class inventory. False proves this exact ASCII name
/// cannot occur; uncertainty must return true.
pub const ClassPresence = struct {
    ctx: *const anyopaque,
    contains: *const fn (*const anyopaque, []const u8) bool,
    starting_state: ?@import("linked_container_absence.zig").StartingState = null,
};

pub const RegistrationSink = struct {
    ctx: *anyopaque,
    enroll: *const fn (*anyopaque, []const u8, []const u8, ?layer.Id) (error{UnsupportedPropertyRegistration} || std.mem.Allocator.Error)!void,
};

pub const max_linked_guard_depth = 4;
pub const GuardedQuery = struct { prelude: []const u8, whole: []const u8 };
pub const LinkedGuardSink = struct {
    ctx: *anyopaque,
    enroll: *const fn (*anyopaque, []const GuardedQuery, []const u8, usize) error{ UnprovedLinkedContainer, OutOfMemory }!void,
    counter: *const fn (*anyopaque, []const u8, []const u8, []const u8) error{ UnprovedCounterStyle, OutOfMemory }!void,
};

const LayerContext = struct {
    active_guards: [max_linked_guard_depth]GuardedQuery = undefined,
    guard_count: usize = 0,
    registrations: ?RegistrationSink = null,
    plan: *layer.Plan,
    parent: ?layer.Id,
    base: usize,
    origins: ?*Origins = null,
    capture_faces: ?CaptureFaceSink = null,
    container_classes: ?ClassPresence = null,
};
pub const Origin = struct { stylesheet_offset: usize, flat_offset: usize };
pub const Origins = struct {
    source: []const u8,
    storage: []Origin,
    count: usize = 0,

    fn mark(self: *Origins, raw: []const u8, flat: usize) GroupError!void {
        if (self.count == self.storage.len) return error.SourceLimit;
        const start = @intFromPtr(self.source.ptr);
        const at = @intFromPtr(raw.ptr);
        if (at < start or at - start >= self.source.len) return error.InvalidSyntax;
        self.storage[self.count] = .{ .stylesheet_offset = at - start, .flat_offset = flat };
        self.count += 1;
    }
};
const GroupError = Error || keyframes.Error || layer.Error || error{ InvalidSyntax, UnsupportedAtRule, UnsupportedSupports, InvalidSupportsCondition, FeatureQueryUnproven, UnsupportedScrollBehaviorFeatureQuery, UnsupportedStaticCursorFeatureQuery, MediaDepth, SourceLimit, UnsupportedPropertyRegistration, UnsupportedNestedQualifiedRule, UnprovedLinkedContainer, UnprovedCounterStyle, OutOfMemory };

fn mark(source: []const u8, begin: usize, needles: []const u8) GroupError!?usize {
    var i = begin;
    while (i < source.len) : (i += 1) {
        const c = source[i];
        if (c == '\'' or c == '"') {
            i += 1;
            while (i < source.len and source[i] != c) : (i += 1) {
                if (source[i] == '\\') {
                    if (i + 1 == source.len) return error.InvalidSyntax;
                    i += 1;
                }
            }
            if (i == source.len) return error.InvalidSyntax;
        } else if (c == '\\') {
            if (i + 1 == source.len or std.mem.indexOfScalar(u8, "\n\r\x0c", source[i + 1]) != null)
                return error.InvalidSyntax;
            // The escaped ASCII byte is never a structural delimiter.
            // Remaining hex digits, UTF-8 continuation bytes and optional
            // termination whitespace cannot be delimiters either. Preserve
            // the raw spelling for the selector/declaration grammar.
            i += 1;
        } else if (c == '/' and i + 1 < source.len and source[i + 1] == '*') {
            const end = std.mem.indexOfPos(u8, source, i + 2, "*/") orelse return error.InvalidSyntax;
            i = end + 1;
        } else if (std.mem.indexOfScalar(u8, needles, c) != null) {
            return i;
        }
    }
    return null;
}

fn closing(source: []const u8, open: usize) GroupError!usize {
    var depth: usize = 1;
    var current = open + 1;
    while (try mark(source, current, "{}")) |next| {
        if (source[next] == '{') {
            depth += 1;
            if (depth > 9) return error.MediaDepth;
        } else {
            depth -= 1;
            if (depth == 0) return next;
        }
        current = next + 1;
    }
    return error.InvalidSyntax;
}

const DeclarationSupport = *const fn ([]const u8) bool;
pub const FeatureState = enum {
    supported,
    rejected,
    unproven,

    fn resolved(value: bool) FeatureState {
        return if (value) .supported else .rejected;
    }

    fn combine(left: FeatureState, right: FeatureState, conjunction: bool) FeatureState {
        const decisive: FeatureState = if (conjunction) .rejected else .supported;
        if (left == decisive or right == decisive) return decisive;
        if (left == .unproven or right == .unproven) return .unproven;
        return resolved(conjunction);
    }

    fn negate(state: FeatureState) FeatureState {
        return switch (state) {
            .supported => .rejected,
            .rejected => .supported,
            .unproven => .unproven,
        };
    }
};
pub const CertifiedDeclarationSupport = *const fn ([]const u8) FeatureState;
/// Static paint projections are not capability promises. Only an actual
/// declaration operand can depend on a projected property's availability.
pub const ReferenceRuntime = enum { unspecified, chromium_158_linux_headless_stock };
pub const FeatureProjection = struct {
    linked_guard_sink: ?LinkedGuardSink = null,
    reference_runtime: ReferenceRuntime = .unspecified,
    fixed_scroll: bool = false,
    outside_cursor: bool = false,
    scripts_off: bool = false,
    initial_keyframes: ?@import("initial_keyframes.zig").Sink = null,

    fn check(self: FeatureProjection, property: []const u8) GroupError!void {
        if (self.outside_cursor and eq(property, "cursor"))
            return error.UnsupportedStaticCursorFeatureQuery;
        if (self.fixed_scroll and (eq(property, "scroll-behavior") or
            eq(property, "overscroll-behavior") or eq(property, "overscroll-behavior-x") or
            eq(property, "overscroll-behavior-y") or eq(property, "overscroll-behavior-inline") or
            eq(property, "overscroll-behavior-block")))
            return error.UnsupportedScrollBehaviorFeatureQuery;
    }

    fn enabled(self: FeatureProjection) bool {
        return self.fixed_scroll or self.outside_cursor;
    }
};

const SupportProbe = union(enum) {
    legacy: struct { function: DeclarationSupport, projection: FeatureProjection },
    certified: struct { function: CertifiedDeclarationSupport, projection: FeatureProjection },

    fn options(self: SupportProbe) FeatureProjection {
        return switch (self) {
            inline else => |probe| probe.projection,
        };
    }

    fn evaluate(self: SupportProbe, raw: []const u8) FeatureState {
        return switch (self) {
            .legacy => |probe| FeatureState.resolved(probe.function(raw)),
            .certified => |probe| evidence: {
                // Blink registers this property behind CSSHangingPunctuation.
                // Stock pinned Linux headless Chromium disables it; a runtime
                // with the flag enabled does not have this capability result.
                if (probe.projection.reference_runtime == .chromium_158_linux_headless_stock) {
                    if (std.mem.indexOfScalar(u8, raw, ':')) |colon| {
                        if (eq(trim(raw[0..colon]), "hanging-punctuation")) break :evidence .rejected;
                    }
                }
                break :evidence probe.function(raw);
            },
        };
    }
};

fn supportsTrivia(source: []const u8) GroupError![]const u8 {
    var rest = trim(source);
    while (std.mem.startsWith(u8, rest, "/*")) {
        const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.InvalidSyntax;
        rest = trim(rest[end + 2 ..]);
    }
    return rest;
}

fn takeWord(rest: *[]const u8, wanted: []const u8) bool {
    const s = rest.*;
    if (s.len <= wanted.len or !eq(s[0..wanted.len], wanted)) return false;
    if (std.mem.indexOfScalar(u8, spaces, s[wanted.len]) == null) return false;
    rest.* = trim(s[wanted.len..]);
    return true;
}

fn supportsSyntaxFailure(probe: SupportProbe) GroupError {
    return if (probe == .certified) error.InvalidSupportsCondition else error.UnsupportedSupports;
}

fn supportTerm(rest: *[]const u8, evaluate: SupportProbe, depth: usize) GroupError!FeatureState {
    if (depth > 8) return error.MediaDepth;
    const source = try supportsTrivia(rest.*);
    if (source.len == 0) return supportsSyntaxFailure(evaluate);
    var open: usize = 0;
    var fun: []const u8 = "";
    if (source[0] != '(') {
        if (evaluate != .certified) return error.UnsupportedSupports;
        // General-enclosed functions have no whitespace before '('.
        open = std.mem.indexOfScalar(u8, source, '(') orelse return error.InvalidSupportsCondition;
        fun = source[0..open];
        var ident = fun;
        if (mediaType(&ident).len != fun.len or ident.len != 0 or fun.len == 0) {
            // Don't mistake an escaped or internationalized function name
            // we haven't tokenized for a definitely invalid rule.
            for (fun) |c| if (c == '\\' or c >= 128) return error.UnsupportedSupports;
            return error.InvalidSupportsCondition;
        }
    }
    var level: usize = 1;
    var current = open + 1;
    const end = b: {
        while (try mark(source, current, "()")) |next| {
            if (source[next] == '(') {
                level += 1;
                if (level > 9) return error.MediaDepth;
            } else {
                level -= 1;
                if (level == 0) break :b next;
            }
            current = next + 1;
        }
        return error.InvalidSyntax;
    };
    const body = try supportsTrivia(source[open + 1 .. end]);
    rest.* = try supportsTrivia(source[end + 1 ..]);
    if (fun.len != 0) {
        if (eq(fun, "selector") or eq(fun, "font-tech") or eq(fun, "font-format") or
            eq(fun, "at-rule") or eq(fun, "named-feature")) return .unproven;
        return .rejected;
    }
    if (body.len == 0) return if (evaluate == .certified) .rejected else error.UnsupportedSupports;

    var first = body;
    if (body[0] == '(' or takeWord(&first, "not"))
        return supportCondition(body, evaluate, depth + 1) catch |err| switch (err) {
            error.InvalidSupportsCondition => .rejected, // Fallback to general-enclosed.
            else => return err,
        };

    // Only the first top-level colon introduced by an identifier can be
    // a declaration separator. Delimiters in comments, strings and function
    // operands are not property names.
    if (try mark(body, 0, ":([")) |i| {
        if (body[i] == ':') {
            const raw_property = trim(body[0..i]);
            var tail = raw_property;
            const property = mediaType(&tail);
            if (property.len != 0 and (try supportsTrivia(tail)).len == 0) {
                try evaluate.options().check(property);
                const value = try supportsTrivia(body[i + 1 ..]);
                if (property.len == raw_property.len and trim(body[i + 1 ..]).len == value.len)
                    return evaluate.evaluate(body);
                // Canonicalize only the two trivia boundaries. Never splice
                // a comment that split a property identifier or a value token.
                var normalized: [1024]u8 = undefined;
                if (property.len + 1 + value.len > normalized.len) return error.UnsupportedSupports;
                @memcpy(normalized[0..property.len], property);
                normalized[property.len] = ':';
                @memcpy(normalized[property.len + 1 ..][0..value.len], value);
                return evaluate.evaluate(normalized[0 .. property.len + 1 + value.len]);
            }
            if (evaluate.options().enabled()) {
                // Escaped/non-ASCII property spellings are outside this
                // tokenizer's proof. Never let them become true via not().
                for (raw_property) |c| if (c == '\\' or c >= 128) return error.UnsupportedSupports;
            }
        }
    }
    if (evaluate != .certified) return error.UnsupportedSupports;
    // A parenthesized unknown function also falls into general-enclosed,
    // except that known extended features may be unimplemented, not false.
    if (std.mem.indexOfScalar(u8, body, '(') != null) {
        var nested = body;
        const nested_result = supportTerm(&nested, evaluate, depth + 1) catch |err| switch (err) {
            error.InvalidSupportsCondition => return .rejected,
            else => return err,
        };
        if (nested.len == 0) return nested_result;
    }
    // General-enclosed content with tokenization outside this slice
    // is kept unproven rather than misclassified as a syntax rejection.
    for (body) |c| if (c == '\\' or c >= 128) return .unproven;
    return .rejected;
}

fn supportCondition(raw: []const u8, evaluate: SupportProbe, depth: usize) GroupError!FeatureState {
    var rest = try supportsTrivia(raw);
    const negate = takeWord(&rest, "not");
    var answer = try supportTerm(&rest, evaluate, depth);
    if (negate) {
        if (rest.len != 0) return supportsSyntaxFailure(evaluate);
        return answer.negate();
    }
    if (rest.len == 0) return answer;
    const conjunction = takeWord(&rest, "and");
    if (!conjunction and !takeWord(&rest, "or")) return supportsSyntaxFailure(evaluate);
    while (true) {
        const next = try supportTerm(&rest, evaluate, depth);
        answer = answer.combine(next, conjunction);
        if (rest.len == 0) return answer;
        if (!takeWord(&rest, if (conjunction) "and" else "or")) return supportsSyntaxFailure(evaluate);
    }
}

/// @import supports() accepts either a declaration or a supports
/// condition. Its tokenizer supplies the outer parentheses, which can
/// serve as the declaration boundary or the nested condition boundary.
pub fn certifiedImportSupports(expression: []const u8, check: CertifiedDeclarationSupport, runtime: ReferenceRuntime) GroupError!bool {
    const probe: SupportProbe = .{ .certified = .{ .function = check, .projection = .{ .reference_runtime = runtime } } };
    return switch (try supportCondition(expression, probe, 0)) {
        .supported => true,
        .rejected => false,
        .unproven => error.FeatureQueryUnproven,
    };
}

fn groupOpening(source: []const u8, recover: bool) GroupError!?usize {
    var kinds: [16]u8 = undefined;
    var level: usize = 0;
    var from: usize = 0;
    while (try mark(source, from, "([{;})]")) |i| {
        switch (source[i]) {
            '(', '[' => {
                if (level == kinds.len) return error.MediaDepth;
                kinds[level] = if (source[i] == '(') ')' else ']';
                level += 1;
            },
            ')', ']' => {
                if (level != 0 and kinds[level - 1] == source[i]) {
                    level -= 1;
                } else if (!recover) return error.InvalidSyntax;
            },
            else => if (level == 0) return i,
        }
        from = i + 1;
    }
    if (level != 0) return error.InvalidSyntax;
    return null;
}

const absence = @import("linked_container_absence.zig");

// Prove every guard leaf incapable of matching, independent of measured
// container size. No declarations, layers or effects from an unmodeled
// nested at-rule are swallowed. Only bounded positive class-anchored leaves
// and represented nested size queries are in this projection.
fn containerLeavesAbsent(source: []const u8, classes: ClassPresence, depth: usize) bool {
    if (depth > 4 or source.len > 64 * 1024) return false;
    var rest = trim(source);
    var count: usize = 0;
    while (rest.len != 0) {
        if (count >= 256) return false;
        count += 1;
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return false;
            rest = trim(rest[end + 2 ..]);
            continue;
        }
        const open = (groupOpening(rest, false) catch return false) orelse return false;
        if (rest[open] != '{') return false;
        const end = closing(rest, open) catch return false;
        if (rest[0] == '@') {
            var nested_query = rest[1..open];
            const kind = word(&nested_query);
            if (eq(kind, "container")) {
                if (@import("container_values.zig").parse(nested_query) == null) return false;
            } else if (eq(kind, "supports") or eq(kind, "media")) {
                // These conditional groups can only apply their children.
                // If every leaf is impossible regardless of condition truth,
                // no feature-support claim is needed. Do not accept layers,
                // registrations or any child that has independent effects.
                if (nested_query.len == 0 or nested_query.len > 1024) return false;
            } else return false;
            if (!containerLeavesAbsent(rest[open + 1 .. end], classes, depth + 1)) return false;
        } else {
            const body = rest[open + 1 .. end];
            // A qualified leaf may contain declaration values only. Never
            // discard nested author rules whose scope effects are unproved.
            if (std.mem.indexOfAny(u8, body, "{}@") != null or
                !(if (classes.starting_state) |witness|
                    absence.startingSelectorsAbsent(rest[0..open], classes.ctx, classes.contains, witness)
                else
                    absence.selectorsAbsent(rest[0..open], classes.ctx, classes.contains))) return false;
        }
        rest = trim(rest[end + 1 ..]);
    }
    return true;
}

const nesting = @import("nesting_subset.zig");
fn appendFlat(out: []u8, len: *usize, bytes: []const u8) GroupError!void {
    if (bytes.len > out.len - len.*) return error.SourceLimit;
    @memcpy(out[len.*..][0..bytes.len], bytes);
    len.* += bytes.len;
}

fn markNormalized(ctx: LayerContext, len: usize, original: []const u8) GroupError!void {
    if (ctx.parent) |id| try ctx.plan.mark(ctx.base + len, id);
    if (ctx.origins) |origins| try origins.mark(original, ctx.base + len);
}

// Emit nested selector branches using the actual parent specificity. Split
// parent declaration runs at each child so declarations after a child do
// not acquire an earlier cascade order. Refuse methods with different
// specificity rules (multiple parents, nested groups) and malformed tails.
fn expandNested(parent: []const u8, body: []const u8, original: []const u8, out: []u8, len: *usize, ctx: LayerContext) GroupError!void {
    if (!nesting.compound(parent) or body.len > 16 * 1024) return error.UnsupportedNestedQualifiedRule;
    var rest = trim(body);
    var declaration_base = rest;
    var count: usize = 0;
    while (rest.len != 0) {
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.InvalidSyntax;
            rest = trim(rest[end + 2 ..]);
            continue;
        }
        const i = (try groupOpening(rest, false)) orelse break;
        if (rest[i] == ';') {
            rest = trim(rest[i + 1 ..]);
            continue;
        }
        if (rest[i] != '{') return error.UnsupportedNestedQualifiedRule;
        if (count == 32) return error.UnsupportedNestedQualifiedRule;
        count += 1;
        const prior = trim(declaration_base[0 .. @intFromPtr(rest.ptr) - @intFromPtr(declaration_base.ptr)]);
        if (prior.len != 0) {
            try markNormalized(ctx, len.*, original);
            try appendFlat(out, len, parent);
            try appendFlat(out, len, "{");
            try appendFlat(out, len, prior);
            try appendFlat(out, len, "}");
        }
        const end = try closing(rest, i);
        const child_body = rest[i + 1 .. end];
        if ((try mark(child_body, 0, "{}")) != null) return error.UnsupportedNestedQualifiedRule;
        var children = std.mem.splitScalar(u8, trim(rest[0..i]), ',');
        try markNormalized(ctx, len.*, rest);
        var branches: usize = 0;
        while (children.next()) |raw| {
            const suffix = nesting.tail(raw) orelse return error.UnsupportedNestedQualifiedRule;
            if (branches == 16) return error.UnsupportedNestedQualifiedRule;
            if (branches != 0) try appendFlat(out, len, ",");
            branches += 1;
            try appendFlat(out, len, parent);
            if (suffix.space_before) try appendFlat(out, len, " ");
            try appendFlat(out, len, suffix.spelling);
        }
        try appendFlat(out, len, "{");
        try appendFlat(out, len, child_body);
        try appendFlat(out, len, "}");
        rest = trim(rest[end + 1 ..]);
        declaration_base = rest;
    }
    const tail = trim(declaration_base);
    if (tail.len != 0) {
        try markNormalized(ctx, len.*, original);
        try appendFlat(out, len, parent);
        try appendFlat(out, len, "{");
        try appendFlat(out, len, tail);
        try appendFlat(out, len, "}");
    }
}

fn group(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    len: *usize,
    depth: usize,
    active: bool,
    evaluate: ?SupportProbe,
    motion: MotionPreference,
    scheme: ColorPreference,
    layer_context: ?LayerContext,
) GroupError!void {
    if (depth > 8) return error.MediaDepth;
    var rest = trim(source);
    while (rest.len != 0) {
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOfPos(u8, rest, 2, "*/") orelse return error.InvalidSyntax;
            rest = trim(rest[end + 2 ..]);
            continue;
        }
        // Stylesheets consume CDO/CDC at the top-level rule boundary only.
        // Inside a supports prelude or a nested group these are not trivia.
        if (depth == 0) {
            const marker: usize = if (std.mem.startsWith(u8, rest, "<!--")) 4 else if (std.mem.startsWith(u8, rest, "-->")) 3 else 0;
            if (marker != 0) {
                rest = trim(rest[marker..]);
                continue;
            }
        }
        var at_prelude = if (rest[0] == '@') rest[1..] else "";
        const at_kind = word(&at_prelude);
        const certified = if (evaluate) |probe| probe == .certified else false;
        const recover_conditional = certified and (eq(at_kind, "supports") or eq(at_kind, "media"));
        const open = (try groupOpening(rest, recover_conditional)) orelse return error.InvalidSyntax;
        if (layer_context) |ctx| if (eq(at_kind, "layer") and rest[open] == ';') {
            if (ctx.guard_count != 0) return error.UnprovedLinkedContainer;
            if (at_kind.ptr != rest[1..].ptr) return error.UnsupportedLayerName;
            const layer_name = rest[1 + at_kind.len .. open];
            if (active) try ctx.plan.statement(ctx.parent, layer_name);
            rest = trim(rest[open + 1 ..]);
            continue;
        };
        if (rest[open] != '{') {
            if (recover_conditional and rest[open] == ';') {
                rest = trim(rest[open + 1 ..]);
                continue;
            }
            if (rest[0] == '@') return error.UnsupportedAtRule;
            return error.InvalidSyntax;
        }
        const end = try closing(rest, open);
        if (rest[0] == '@') {
            var rule = rest[1..open];
            const kind = word(&rule);
            if (if (layer_context) |ctx| ctx.guard_count != 0 else false) {
                if (!eq(kind, "supports") and !eq(kind, "media") and !eq(kind, "container")) return error.UnprovedLinkedContainer;
            }
            if (eq(kind, "layer")) {
                const ctx = layer_context orelse return error.UnsupportedAtRule;
                if (kind.ptr != rest[1..].ptr) return error.UnsupportedLayerName;
                const parent = if (active) try ctx.plan.block(ctx.parent, rule) else ctx.parent;
                try group(rest[open + 1 .. end], width, height, out, len, depth + 1, active, evaluate, motion, scheme, .{ .plan = ctx.plan, .parent = parent, .base = ctx.base, .origins = ctx.origins, .container_classes = ctx.container_classes, .registrations = ctx.registrations });
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            if (eq(kind, "starting-style")) {
                const ctx = layer_context orelse return error.UnsupportedAtRule;
                const classes = ctx.container_classes orelse return error.UnsupportedAtRule;
                if (trim(rule).len != 0 or !containerLeavesAbsent(rest[open + 1 .. end], classes, 0))
                    return error.UnsupportedAtRule;
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            if (eq(kind, "container")) {
                const ctx = layer_context orelse return error.UnsupportedAtRule;
                const classes = ctx.container_classes orelse return error.UnsupportedAtRule;
                const sized_query = @import("container_values.zig").parse(rule) orelse return error.UnsupportedAtRule;
                var class_only = classes;
                class_only.starting_state = null;
                if (!containerLeavesAbsent(rest[open + 1 .. end], class_only, 0)) {
                    if (evaluate == null or evaluate.?.options().linked_guard_sink == null)
                        return error.UnsupportedAtRule;
                    if (sized_query.name != null) return error.UnprovedLinkedContainer;
                    if (active) {
                        var guarded = ctx;
                        if (guarded.guard_count == guarded.active_guards.len) return error.UnprovedLinkedContainer;
                        guarded.active_guards[guarded.guard_count] = .{ .prelude = rule, .whole = rest[0 .. end + 1] };
                        guarded.guard_count += 1;
                        try group(rest[open + 1 .. end], width, height, out, len, depth + 1, active, evaluate, motion, scheme, guarded);
                    }
                }
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            if (eq(kind, "-moz-document")) {
                // Chromium 158 never exposes this Mozilla-only rule to its
                // author CSSOM. Ignore its syntactically balanced payload,
                // not known CSS conditionals or unrelated at-rules.
                const opts = if (evaluate) |probe| probe.options() else FeatureProjection{};
                if (!opts.scripts_off or opts.reference_runtime != .chromium_158_linux_headless_stock or
                    opts.linked_guard_sink == null or kind.ptr != rest[1..].ptr)
                    return error.UnsupportedAtRule;
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            if (eq(kind, "counter-style")) {
                const probe = evaluate orelse return error.UnsupportedAtRule;
                const sink = probe.options().linked_guard_sink orelse return error.UnsupportedAtRule;
                // A definition is retained as an obligation, never treated
                // as a cascade declaration or silently discarded.
                if (layer_context == null or depth != 0 or layer_context.?.parent != null or !active)
                    return error.UnprovedCounterStyle;
                try sink.counter(sink.ctx, rule, rest[open + 1 .. end], rest[0 .. end + 1]);
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            if (eq(kind, "property")) {
                const ctx = layer_context orelse return error.UnsupportedAtRule;
                const sink = ctx.registrations orelse return error.UnsupportedAtRule;
                if (kind.ptr != rest[1..].ptr) return error.UnsupportedPropertyRegistration;
                if (active) try sink.enroll(sink.ctx, trim(rule), rest[open + 1 .. end], ctx.parent);
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            if (eq(kind, "font-face")) {
                // Enrollment is exclusively an explicit host-certified
                // root author rule. Unknown/conditional faces keep failing
                // closed, even in an inactive media group.
                const ctx = layer_context orelse return error.UnsupportedAtRule;
                const sink = ctx.capture_faces orelse return error.UnsupportedAtRule;
                if (!active or depth != 0 or ctx.parent != null or trim(rule).len != 0 or
                    !sink.enroll(sink.ctx, rest[open + 1 .. end]))
                    return error.UnsupportedAtRule;
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            if (eq(kind, "keyframes")) {
                const opts = if (evaluate) |probe| probe.options() else FeatureProjection{};
                const enclosing_layer = if (layer_context) |ctx| ctx.parent else null;
                if (active and enclosing_layer != null and
                    (opts.linked_guard_sink == null or opts.initial_keyframes == null))
                    return error.UnsupportedAtRule;
                // This one-shot roster has no conditional animation-name
                // scope tied to per-element guarded layout.
                if (active and layer_context != null and layer_context.?.guard_count != 0)
                    return error.UnprovedLinkedContainer;
                // Named definitions are not declarations in the ordinary
                // cascade. Retain active definitions only for the fixed initial
                // sampler. Other profiles still only validate the structure.
                const parsed = try keyframes.parse(rule, rest[open + 1 .. end]);
                if (active) if (if (evaluate) |probe| probe.options().initial_keyframes else null) |sink|
                    try sink.enroll(sink.ctx, &parsed, enclosing_layer);
                rest = trim(rest[end + 1 ..]);
                continue;
            }
            const selected = if (eq(kind, "media")) b: {
                if (!certified and rule.len == 0) return error.UnsupportedMedia;
                const projection: FeatureProjection = if (certified) evaluate.?.options() else .{};
                break :b try queryList(rule, .{ .width = width, .height = height, .motion = motion, .scheme = scheme, .reference_runtime = projection.reference_runtime, .scripts_off = projection.scripts_off }, certified);
            } else if (eq(kind, "supports")) switch (supportCondition(rule, evaluate orelse return error.UnsupportedAtRule, 0) catch |err| switch (err) {
                error.InvalidSupportsCondition => FeatureState.rejected,
                else => return err,
            }) {
                .supported => true,
                .rejected => false,
                .unproven => if (active) return error.FeatureQueryUnproven else false,
            } else return error.UnsupportedAtRule;
            try group(rest[open + 1 .. end], width, height, out, len, depth + 1, active and selected, evaluate, motion, scheme, layer_context);
        } else if (active) {
            if (layer_context) |ctx| if (evaluate) |probe| {
                const opts = probe.options();
                const body = rest[open + 1 .. end];
                if (opts.scripts_off and opts.fixed_scroll and opts.reference_runtime == .chromium_158_linux_headless_stock and
                    (try mark(body, 0, "{}")) != null)
                {
                    if (ctx.guard_count != 0) return error.UnprovedLinkedContainer;
                    try expandNested(trim(rest[0..open]), body, rest, out, len, ctx);
                    rest = trim(rest[end + 1 ..]);
                    continue;
                }
            };
            if (layer_context) |ctx| {
                if (ctx.parent) |id| try ctx.plan.mark(ctx.base + len.*, id);
                if (ctx.origins) |origins| try origins.mark(rest, ctx.base + len.*);
                if (ctx.guard_count != 0) {
                    const sink = (evaluate orelse return error.UnprovedLinkedContainer).options().linked_guard_sink orelse return error.UnprovedLinkedContainer;
                    try sink.enroll(sink.ctx, ctx.active_guards[0..ctx.guard_count], rest[0 .. end + 1], ctx.base + len.*);
                }
            }
            if (end + 1 > out.len - len.*) return error.SourceLimit;
            @memcpy(out[len.*..][0 .. end + 1], rest[0 .. end + 1]);
            len.* += end + 1;
        }
        rest = trim(rest[end + 1 ..]);
    }
}

/// Extract only matching media rules; each stylesheet is independently scoped.
pub fn flatten(source: []const u8, width: u32, height: u32, out: []u8) GroupError!usize {
    var len: usize = 0;
    try group(source, width, height, out, &len, 0, true, null, .no_preference, .light, null);
    return len;
}

pub fn flattenWithSupports(source: []const u8, width: u32, height: u32, out: []u8, evaluate: DeclarationSupport) GroupError!usize {
    return flattenWithMotion(source, width, height, out, evaluate, .no_preference);
}

pub fn flattenWithMotion(source: []const u8, width: u32, height: u32, out: []u8, evaluate: DeclarationSupport, motion: MotionPreference) GroupError!usize {
    return flattenWithPreferences(source, width, height, out, evaluate, motion, .light);
}

pub fn flattenWithPreferences(source: []const u8, width: u32, height: u32, out: []u8, evaluate: DeclarationSupport, motion: MotionPreference, scheme: ColorPreference) GroupError!usize {
    return flattenWithProjection(source, width, height, out, evaluate, motion, scheme, .{});
}

pub fn flattenWithProjection(source: []const u8, width: u32, height: u32, out: []u8, evaluate: DeclarationSupport, motion: MotionPreference, scheme: ColorPreference, projection: FeatureProjection) GroupError!usize {
    var len: usize = 0;
    try group(source, width, height, out, &len, 0, true, .{ .legacy = .{ .function = evaluate, .projection = projection } }, motion, scheme, null);
    return len;
}

test "conditional groups preserve ordinary rules and protect quoted delimiters" {
    const css = "p{display:none}@media screen and (min-width:640px){[data-label='{;}']{display:block}@media (orientation:portrait){p{display:none}}}button{color:#abcdef}";
    var out: [256]u8 = undefined;
    var n = try flatten(css, 640, 480, &out);
    try std.testing.expectEqualStrings("p{display:none}[data-label='{;}']{display:block}button{color:#abcdef}", out[0..n]);
    n = try flatten(css, 630, 480, &out);
    try std.testing.expectEqualStrings("p{display:none}button{color:#abcdef}", out[0..n]);
    try std.testing.expectError(error.InvalidSyntax, flatten("@media print{button{color:#abcdef}", 640, 480, &out));
    try std.testing.expectError(error.UnsupportedAtRule, flatten("@import 'other.css';", 640, 480, &out));
    try std.testing.expectError(error.UnsupportedMedia, flatten("@media {p{display:none}}", 640, 480, &out));
}

test "media relative lengths use the initial 16px profile at fractional boundaries" {
    try std.testing.expect(!try matches("(min-width:40em)", 639, 200));
    try std.testing.expect(try matches("(min-width:40em)", 640, 200));
    try std.testing.expect(try matches("(width:40REM)", 640, 200));
    try std.testing.expect(!try matches("(min-width:40.03125rem)", 640, 200));
    try std.testing.expect(try matches("(min-width:40.03125rem)", 641, 200));
    try std.testing.expect(try matches("(max-width:+40.03125em)", 640, 200));
    try std.testing.expect(!try matches("(width:640.5px)", 640, 200));
    for ([_][]const u8{ "(width:40 rem)", "(width:NaNem)", "(width:4.em)", "(width:1.2.3px)" }) |invalid|
        try std.testing.expectError(error.UnsupportedMedia, matches(invalid, 640, 200));
}

test "range syntax compares on either side or as two ordered bounds" {
    const e = std.testing.expect;
    try e(try matches("(40em <= width < 41rem)", 640, 240));
    try e(!try matches("(40em <= width < 41rem)", 656, 240));
    try e(try matches("(41rem > width >= 40em)", 640, 240));
    try e(!try matches("(640px < width)", 640, 240));
    try e(try matches("(height = 15rem)", 640, 240));
    try e(try matches("(width)", 640, 240));
    try e(try matches("(min-width:-100px) and (height > -1em)", 640, 240));
    try e(!try matches("(max-width:-100px)", 640, 240));
    try e(try matches("(width > 0)", 640, 240));
    for ([_][]const u8{ "(640px <= width > 1px)", "(1px = width < 640px)", "(width <= height)", "(width >> 1px)", "(width = 12)", "(orientation > 0)" }) |invalid|
        try std.testing.expectError(error.UnsupportedMedia, matches(invalid, 640, 240));
}

test "reduced motion discrete and boolean forms use profile preference" {
    const e = std.testing.expect;
    try e(try matchesWithMotion("(prefers-reduced-motion)", 600, 300, .reduce));
    try e(!try matchesWithMotion("(prefers-reduced-motion)", 600, 300, .no_preference));
    try e(try matchesWithMotion("screen and (max-width:600px) and (prefers-reduced-motion:REDUCE)", 600, 300, .reduce));
    try e(!try matchesWithMotion("screen and (max-width:599px) and (prefers-reduced-motion:reduce)", 600, 300, .reduce));
    try e(try matches("(prefers-reduced-motion:no-preference)", 600, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(min-prefers-reduced-motion:reduce)", 600, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(prefers-reduced-motion:unknown)", 600, 300));
}

test "light and dark are independent discrete preferences and both boolean true" {
    const expect = std.testing.expect;
    try expect(try matchesWithPreferences("(prefers-color-scheme)", 640, 300, .reduce, .light));
    try expect(try matchesWithPreferences("(prefers-color-scheme)", 640, 300, .no_preference, .dark));
    try expect(try matches("(prefers-color-scheme:light)", 640, 300));
    try expect(!try matchesWithMotion("(prefers-color-scheme:dark)", 640, 300, .reduce));
    try expect(try matchesWithPreferences("(prefers-color-scheme:DaRK) and (prefers-reduced-motion:reduce) and (width >= 640px)", 640, 300, .reduce, .dark));
    try expect(!try matchesWithPreferences("(prefers-color-scheme:dark) and (prefers-reduced-motion:reduce)", 640, 300, .no_preference, .dark));
    try expect(try matchesWithPreferences("print, (prefers-color-scheme:dark)", 640, 300, .no_preference, .dark));
    try std.testing.expectError(error.UnsupportedMedia, matches("(prefers-color-scheme:no-preference)", 640, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(prefers-color-scheme > dark)", 640, 300));
    try std.testing.expectError(error.UnsupportedMedia, matches("(min-prefers-color-scheme:dark)", 640, 300));
}

test "color preference reaches nested media and preserves legacy default" {
    const source = "@media (prefers-color-scheme:light){p{color:black}} @media (prefers-color-scheme:dark){p{color:white}@media (prefers-reduced-motion){p{background:black}}}";
    const support = struct {
        fn yes(_: []const u8) bool {
            return true;
        }
    }.yes;
    var out: [128]u8 = undefined;
    const light_len = try flatten(source, 640, 300, &out);
    try std.testing.expectEqualStrings("p{color:black}", out[0..light_len]);
    const dark_len = try flattenWithPreferences(source, 640, 300, &out, support, .reduce, .dark);
    try std.testing.expectEqualStrings("p{color:white}p{background:black}", out[0..dark_len]);
}

test "media conditions preserve whole-query negation and explicit grouping" {
    const expect = std.testing.expect;
    try expect(try matches("not screen and (width < 600px)", 640, 320));
    try expect(!try matches("not screen and (width >= 600px)", 640, 320));
    try expect(try matches("only screen and not (width: 600px)", 640, 320));
    try expect(try matches("not print and (width: 640px)", 640, 320));
    try expect(!try matches("tv, speech, print", 640, 320));
    try expect(try matches("((width: 640px) and (height < 400px)) or (orientation: portrait)", 640, 320));
    try expect(try matches("not ((width: 200px) or (width: 400px))", 640, 320));
    try expect(!try matches("not ((width: 200px) or (height: 320px))", 640, 320));
    for ([_][]const u8{
        "(width) and (height) or (width)", "screen and (width) or (height)",           "not (width) and (height)",
        "screen and ((width)",             "(width) or (made-up-future-feature: 1px)", "(((((((((width)))))))))",
    }) |raw| try std.testing.expectError(error.UnsupportedMedia, matches(raw, 640, 320));
}

test "media ratios compare reduced equivalent values and viewport boundaries" {
    const expect = std.testing.expect;
    try expect(try matches("(aspect-ratio: 8 / 4)", 640, 320));
    try expect(try matches("(aspect-ratio: 2)", 640, 320));
    try expect(try matches("(1.5 < aspect-ratio <= 8 / 4)", 640, 320));
    try expect(try matches("(2/1 >= aspect-ratio > 1/1)", 640, 320));
    try expect(!try matches("(aspect-ratio < 2/1)", 640, 320));
    try expect(!try matches("(min-aspect-ratio: 2.01/1)", 640, 320));
    try expect(try matches("(max-aspect-ratio: +2 / 1.00)", 640, 320));
    try expect(try matches("(aspect-ratio: .5)", 320, 640));
    try expect(try matches("(aspect-ratio)", 640, 320));
    try expect(!try matches("(min-aspect-ratio: 1/0)", 640, 320));
    try expect(try matches("(max-aspect-ratio: 0/0)", 640, 320));
    for ([_][]const u8{ "(aspect-ratio: -1/1)", "(aspect-ratio: 1//1)" }) |raw|
        try std.testing.expectError(error.UnsupportedMedia, matches(raw, 640, 320));
}

test "media absolute length units use CSS pixels and accept numeric exponents" {
    for ([_][]const u8{ "1in", "72pt", "6pc", "2.54CM", "25.4mm", "101.6q", "9.6e1px", "6em" }) |value| {
        var buf: [96]u8 = undefined;
        const raw = try std.fmt.bufPrint(&buf, "(width: {s})", .{value});
        try std.testing.expect(try matches(raw, 96, 200));
        try std.testing.expect(!try matches(raw, 95, 200));
        try std.testing.expect(!try matches(raw, 97, 200));
    }
    for ([_][]const u8{ "(width: 1e+px)", "(width: 6 em)", "(width: 1e999px)" }) |raw|
        try std.testing.expectError(error.UnsupportedMedia, matches(raw, 96, 200));
}

test "screen media math applies a typed ratio, resolution, and color profile" {
    const expect = std.testing.expect;
    try expect(try matches("(width >= calc(10em + 1px))", 640, 320));
    try expect(try matches("(aspect-ratio > calc(59/79))", 640, 320));
    try expect(try matches("(aspect-ratio >= calc(sign(17px - 1rem) * 2) / calc(sign(18px - 1rem)))", 640, 320));
    try expect(try matches("(resolution >= calc(2x - 96dpi)) and (color: 8) and (not (monochrome))", 640, 320));
    try expect(try matches("example-v2, not unknown-3 and (min-width:1px)", 640, 320));
    try expect(!try matches("(resolution < -1dppx) or (color-index > 0)", 640, 320));
    try std.testing.expectError(error.UnsupportedMedia, matches("(resolution:12px)", 640, 320));
}

pub fn flattenCertified(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    evaluate: CertifiedDeclarationSupport,
    motion: MotionPreference,
    scheme: ColorPreference,
) GroupError!usize {
    return flattenCertifiedWithProjection(source, width, height, out, evaluate, motion, scheme, .{});
}

pub fn flattenCertifiedWithProjection(source: []const u8, width: u32, height: u32, out: []u8, evaluate: CertifiedDeclarationSupport, motion: MotionPreference, scheme: ColorPreference, projection: FeatureProjection) GroupError!usize {
    var len: usize = 0;
    try group(source, width, height, out, &len, 0, true, .{ .certified = .{ .function = evaluate, .projection = projection } }, motion, scheme, null);
    return len;
}

/// Return flat declarations plus source-offset layer marks. A single plan
/// must be passed in document order across every approved stylesheet.
pub fn flattenCertifiedWithLayers(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    evaluate: CertifiedDeclarationSupport,
    motion: MotionPreference,
    scheme: ColorPreference,
    projection: FeatureProjection,
    plan: *layer.Plan,
    output_base: usize,
) GroupError!usize {
    return flattenCertifiedWithLayersAndFonts(source, width, height, out, evaluate, motion, scheme, projection, plan, output_base, null);
}

pub fn flattenCertifiedWithLayersAndFonts(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    evaluate: CertifiedDeclarationSupport,
    motion: MotionPreference,
    scheme: ColorPreference,
    projection: FeatureProjection,
    plan: *layer.Plan,
    output_base: usize,
    capture_faces: ?CaptureFaceSink,
) GroupError!usize {
    return flattenCertifiedWithLinkedGuards(source, width, height, out, evaluate, motion, scheme, projection, plan, output_base, capture_faces, null);
}

pub fn flattenCertifiedWithLinkedGuards(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    evaluate: CertifiedDeclarationSupport,
    motion: MotionPreference,
    scheme: ColorPreference,
    projection: FeatureProjection,
    plan: *layer.Plan,
    output_base: usize,
    capture_faces: ?CaptureFaceSink,
    classes: ?ClassPresence,
) GroupError!usize {
    return flattenCertifiedWithRegistrations(source, width, height, out, evaluate, motion, scheme, projection, plan, output_base, capture_faces, classes, null);
}

pub fn flattenCertifiedWithRegistrations(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    evaluate: CertifiedDeclarationSupport,
    motion: MotionPreference,
    scheme: ColorPreference,
    projection: FeatureProjection,
    plan: *layer.Plan,
    output_base: usize,
    capture_faces: ?CaptureFaceSink,
    classes: ?ClassPresence,
    registrations: ?RegistrationSink,
) GroupError!usize {
    var len: usize = 0;
    try group(source, width, height, out, &len, 0, true, .{ .certified = .{ .function = evaluate, .projection = projection } }, motion, scheme, .{
        .plan = plan,
        .parent = null,
        .base = output_base,
        .capture_faces = capture_faces,
        .container_classes = classes,
        .registrations = registrations,
    });
    return len;
}

/// Standalone author collector only. Existing renderer flattening never
/// receives a guard carrier or these detached source observations.
pub fn flattenCertifiedWithOrigins(
    source: []const u8,
    width: u32,
    height: u32,
    out: []u8,
    evaluate: CertifiedDeclarationSupport,
    motion: MotionPreference,
    scheme: ColorPreference,
    projection: FeatureProjection,
    plan: *layer.Plan,
    origins: *Origins,
) GroupError!usize {
    if (source.ptr != origins.source.ptr or source.len != origins.source.len or origins.count != 0)
        return error.InvalidSyntax;
    var len: usize = 0;
    try group(source, width, height, out, &len, 0, true, .{ .certified = .{ .function = evaluate, .projection = projection } }, motion, scheme, .{
        .plan = plan,
        .parent = null,
        .base = 0,
        .origins = origins,
    });
    return len;
}

test "certified supports cannot mistake a capability gap for unsupported syntax" {
    const probe = struct {
        fn sample(raw: []const u8) FeatureState {
            if (eq(raw, "color: red")) return .supported;
            if (eq(raw, "color: 20px")) return .rejected;
            return .unproven;
        }
    }.sample;
    var out: [160]u8 = undefined;
    const passing = "@supports (color: red) or (other: value) {p{color:green}}" ++ "@supports (color: 20px) and (other: value) {p{color:red}}" ++ "@supports not (color: 20px) {a{color:blue}}";
    const len = try flattenCertified(passing, 800, 600, &out, probe, .no_preference, .light);
    try std.testing.expectEqualStrings("p{color:green}a{color:blue}", out[0..len]);
    for ([_][]const u8{
        "@supports not (other: value){p{color:red}}",
        "@supports (other: value) and (color: red){p{color:red}}",
        "@supports (color: 20px) or (other: value){p{color:red}}",
    }) |unknown| try std.testing.expectError(error.FeatureQueryUnproven, flattenCertified(unknown, 800, 600, &out, probe, .no_preference, .light));
}

test "certified media discards only malformed branches and keeps indeterminate conditions inert" {
    const probe = struct {
        fn any(_: []const u8) FeatureState {
            return .unproven;
        }
    }.any;
    const css = "@media not and{p{color:red}} @media or, screen and (width){p{color:green}}" ++ "@media not (color-gamut:dci-p3){p{color:red}}" ++ "@media (color-gamut:srgb) and (grid:calc(2 * sign(1rem - 16px))){a{color:blue}}";
    var out: [160]u8 = undefined;
    const len = try flattenCertified(css, 800, 600, &out, probe, .no_preference, .light);
    try std.testing.expectEqualStrings("p{color:green}a{color:blue}", out[0..len]);
    try std.testing.expectError(error.UnsupportedMedia, flattenCertified(
        "@media screen and (width:4ch){p{color:red}}",
        800,
        600,
        &out,
        probe,
        .no_preference,
        .light,
    ));
}

test "certified conditional recovery stays local and respects general-enclosed features" {
    const probe = struct {
        fn sample(raw: []const u8) FeatureState {
            return if (eq(raw, "color: green")) .supported else .unproven;
        }
    }.sample;
    const css = "@supports (color: green)); @supports (color: green)) {p{color:red}}" ++ "@supports not extension-name(){a{color:blue}} @supports (extension-name()){p{color:red}}" ++ "@supports (color: green) {p{color:green}}";
    var out: [160]u8 = undefined;
    const n = try flattenCertified(css, 800, 600, &out, probe, .no_preference, .light);
    try std.testing.expectEqualStrings("a{color:blue}p{color:green}", out[0..n]);
    try std.testing.expectError(error.FeatureQueryUnproven, flattenCertified(
        "@supports not selector(:has(a)) {p{color:red}}",
        800,
        600,
        &out,
        probe,
        .no_preference,
        .light,
    ));
}

test "group boundaries preserve escapes instead of treating them as structural tokens" {
    const base = ".\\'quoted\\\"\\{literal\\}\\[x\\]\\(y\\).a\\3a b{color:blue}";
    const rule = "@media screen {" ++ base ++ "} p{color:green}";
    var out: [512]u8 = undefined;
    const n = try flatten(rule, 800, 600, &out);
    try std.testing.expectEqualStrings(base ++ "p{color:green}", out[0..n]);
    const comment = ".a\\/*not-comment{color:blue}";
    const c = try flatten(comment ++ "p{color:green}", 800, 600, &out);
    try std.testing.expectEqualStrings(comment ++ "p{color:green}", out[0..c]);
    try std.testing.expectError(error.InvalidSyntax, flatten("@media screen {.x\\\n{color:red}}", 800, 600, &out));
    try std.testing.expectError(error.InvalidSyntax, flatten("@media screen {.x{color:red}\\", 800, 600, &out));
}

test "fixed author palette resolves forced-colors but does not negate unknown values" {
    const view: QueryEnvironment = .{ .width = 1280, .height = 800, .motion = .no_preference, .scheme = .dark };
    try std.testing.expect(try queryList("(forced-colors: NONE) and (prefers-color-scheme: dark)", view, true));
    try std.testing.expect(!try queryList("(forced-colors: active), (forced-colors)", view, true));
    try std.testing.expect(try queryList("not (forced-colors)", view, true));
    try std.testing.expect(try queryList("not all and (forced-colors: active)", view, true));
    for ([_][]const u8{ "0", "no-preference", "10px", "active 0", "none active", "active/none" }) |token| {
        var text: [256]u8 = undefined;
        const unknown = try std.fmt.bufPrint(&text, "(forced-colors: {s}), not all and (forced-colors: {s})", .{ token, token });
        try std.testing.expect(!try queryList(unknown, view, true));
    }
    try std.testing.expectError(error.UnsupportedMedia, queryList("(forced-colors: act\\69 ve)", view, true));
    try std.testing.expectError(error.UnsupportedMedia, queryList("(forced-colors: /* comment */ active)", view, true));

    // This is a diagnostic of the distinct active state, not an available
    // renderer profile. Do not expose it without paint-time forced colors.
    var active = view;
    active.forced_colors = .active;
    try std.testing.expect(try queryList("(forced-colors) and (forced-colors: active)", active, true));
    try std.testing.expect(!try queryList("(forced-colors: none)", active, true));
}

test "pointer capability media is independent of DOM hover and preserves complete negation" {
    const screen: QueryEnvironment = .{ .width = 800, .height = 600, .motion = .no_preference, .scheme = .light };
    var touch = screen;
    touch.interaction = .emulated_touch;
    const rows = [_]struct { []const u8, bool, bool }{
        .{ "(hover)", true, false },
        .{ "(hover: hover)", true, false },
        .{ "(hover: none)", false, true },
        .{ "(any-hover)", true, false },
        .{ "(any-hover: hover)", true, false },
        .{ "(any-hover: none)", false, true },
        .{ "(pointer)", true, true },
        .{ "(pointer: fine)", true, false },
        .{ "(pointer: coarse)", false, true },
        .{ "(pointer: none)", false, false },
        .{ "(any-pointer)", true, true },
        .{ "(any-pointer: fine)", true, false },
        .{ "(any-pointer: coarse)", false, true },
        .{ "(any-pointer: none)", false, false },
        .{ "not all and (hover:hover)", false, true },
        .{ "not (hover:hover)", false, true },
        .{ "not all and (hover:bogus)", false, false },
        .{ "not (hover:bogus)", false, false },
        .{ "not all and (hover:hover) and (width:800px)", false, true },
        .{ "not all and (hover:hover) and (width:799px)", true, true },
    };
    for (rows) |row| {
        try std.testing.expectEqual(row[1], try queryList(row[0], screen, true));
        try std.testing.expectEqual(row[2], try queryList(row[0], touch, true));
    }
}

test "desktop projection omits Tailwind's negated hover media branch without editing selector state" {
    const css = "button{color:red}@media not all and (hover:hover){button{color:green}}" ++ "@media (hover:hover){button:hover{color:blue}}";
    var out: [160]u8 = undefined;
    const n = try flatten(css, 800, 600, &out);
    try std.testing.expectEqualStrings("button{color:red}button:hover{color:blue}", out[0..n]);
}

test "stock pinned Chromium hanging-punctuation capability preserves the actual fallback" {
    const probe = struct {
        fn evidence(raw: []const u8) FeatureState {
            if (eq(raw, "color:green")) return .supported;
            return .unproven;
        }
    }.evidence;
    const source = "@supports (hanging-punctuation:first){p{color:red}}" ++
        "@supports not (HANGING-PUNCTUATION:var(--tw)){p{color:green}}";
    var out: [512]u8 = undefined;
    try std.testing.expectError(error.FeatureQueryUnproven, flattenCertified(source, 800, 600, &out, probe, .no_preference, .light));
    const view: FeatureProjection = .{ .reference_runtime = .chromium_158_linux_headless_stock };
    const n = try flattenCertifiedWithProjection(source, 800, 600, &out, probe, .no_preference, .light, view);
    try std.testing.expectEqualStrings("p{color:green}", out[0..n]);
    try std.testing.expectError(error.FeatureQueryUnproven, flattenCertifiedWithProjection(
        "@supports not (future-punctuation:first){p{color:red}}",
        800,
        600,
        &out,
        probe,
        .no_preference,
        .light,
        view,
    ));
}

test "stock pinned unforced media profile has no contrast preference" {
    const ref: ReferenceRuntime = .chromium_158_linux_headless_stock;
    for ([_][]const u8{
        "(prefers-contrast:no-preference)",
        "not (prefers-contrast)",
        "not all and (prefers-contrast:more)",
        "(prefers-contrast:NO-PREFERENCE) and (forced-colors:none)",
    }) |q| try std.testing.expect(try matchesWithReference(q, 800, 600, .no_preference, .light, ref));
    for ([_][]const u8{
        "(prefers-contrast)",
        "(prefers-contrast:more)",
        "(prefers-contrast:less)",
        "(prefers-contrast:custom)",
        "(prefers-contrast:bogus)",
        "not (prefers-contrast:bogus)",
    }) |q| try std.testing.expect(!try matchesWithReference(q, 800, 600, .no_preference, .light, ref));
    try std.testing.expectError(error.UnsupportedMedia, matches("(prefers-contrast:no-preference)", 800, 600));
    try std.testing.expectError(error.UnsupportedMedia, matchesWithReference("(prefers-contrast: /* comment */ more)", 800, 600, .no_preference, .light, ref));
    const forced_palette: QueryEnvironment = .{ .width = 800, .height = 600, .motion = .no_preference, .scheme = .light, .forced_colors = .active, .reference_runtime = ref };
    try std.testing.expectError(error.UnsupportedMedia, queryList("(prefers-contrast:custom)", forced_palette, true));
}

test "unimplemented stock inverted-colors remains unknown through negation or an OR rescue" {
    const view: QueryEnvironment = .{ .width = 1280, .height = 800, .motion = .no_preference, .scheme = .light, .reference_runtime = .chromium_158_linux_headless_stock };
    try std.testing.expect(!try queryList("(inverted-colors:inverted)", view, true));
    try std.testing.expect(!try queryList("(inverted-colors:none)", view, true));
    try std.testing.expect(!try queryList("not (inverted-colors)", view, true));
    try std.testing.expect(!try queryList("not (inverted-colors:none)", view, true));
    try std.testing.expect(try queryList("(inverted-colors:inverted), (min-width:1000px)", view, true));
    try std.testing.expectError(error.UnsupportedMedia, queryList("(inverted-colors:none)", .{ .width = 1280, .height = 800, .motion = .no_preference, .scheme = .light }, true));
}

test "bounded stock nesting preserves child lists and declaration runs in author order" {
    var out: [768]u8 = undefined;
    var storage: [16]layer.Mark = undefined;
    var roster = layer.Plan.init(&storage);
    const spec: FeatureProjection = .{ .reference_runtime = .chromium_158_linux_headless_stock, .scripts_off = true, .fixed_scroll = true };
    const allow = struct {
        fn leaf(_: []const u8) FeatureState {
            return .supported;
        }
    }.leaf;
    const nested = "@layer a{html.dark{color:red;table td,table th{border-color:green} &.dark{color:blue} color:yellow;}}";
    const len = try flattenCertifiedWithLayers(nested, 1280, 800, &out, allow, .no_preference, .light, spec, &roster, 0);
    try std.testing.expectEqualStrings("html.dark{color:red;}html.dark table td,html.dark table th{border-color:green}html.dark.dark{color:blue}html.dark{color:yellow;}", out[0..len]);
    try std.testing.expectEqual(@as(usize, 4), roster.marked);
    for (roster.storage[0..roster.marked]) |entry| try std.testing.expectEqual(@as(layer.Id, 0), entry.id);
    for ([_][]const u8{ "div, aside { p { color: red } }", "div { @media(width > 300px) { color: red } }", "div { p { b { color: red } } }", "div { p, { color: red } }" }) |invalid| {
        roster = layer.Plan.init(&storage);
        try std.testing.expectError(error.UnsupportedNestedQualifiedRule, flattenCertifiedWithLayers(invalid, 1280, 800, &out, allow, .no_preference, .light, spec, &roster, 0));
    }
}

test "absence traverses conditional groups but does not project a live or effectful child" {
    const inventory = struct {
        fn contains(_: *const anyopaque, value: []const u8) bool {
            return std.mem.eql(u8, value, "live");
        }
    };
    const witness: u8 = 0;
    const classes: ClassPresence = .{ .ctx = &witness, .contains = inventory.contains };
    const nested = "@supports (background-image:linear-gradient(in lab, red, red)){";
    try std.testing.expect(containerLeavesAbsent(nested ++ ".missing{color:red}}", classes, 0));
    try std.testing.expect(containerLeavesAbsent("@media(max-width:800px){" ++ nested ++ ".missing{color:red}}}", classes, 0));
    try std.testing.expect(!containerLeavesAbsent(nested ++ ".missing,.live{color:red}}", classes, 0));
    try std.testing.expect(!containerLeavesAbsent(nested ++ "body{color:red}}", classes, 0));
    try std.testing.expect(!containerLeavesAbsent(nested ++ "@property --x{syntax:'*';inherits:false}}", classes, 0));
    try std.testing.expect(!containerLeavesAbsent(nested ++ "@layer alpha{.missing{color:red}}}", classes, 0));
    try std.testing.expect(!containerLeavesAbsent("@supports{.missing{color:red}}", classes, 0));
}
