//! Inert CSS data-SVG image syntax. Validating declarations never performs I/O.
const std = @import("std");
pub const BackgroundQ4 = @import("background_q4.zig");
pub const IndexedPng = @import("indexed_png.zig");
pub const DiagonalLinear = @import("diagonal_linear.zig");
pub const Layered = @import("layered_gradient.zig");
pub const Conic = @import("conic_gradient.zig");
const cssom = @import("cssom_values.zig");
const F = @import("font_length.zig");
const Color = @import("color_cssom.zig");
pub const MissingStatus = enum { not_found, gone };
pub const OfflineImages = struct {
    ctx: *const anyopaque,
    read: *const fn (*const anyopaque, []const u8) ?MissingStatus,
    svg: ?*const fn (*const anyopaque, []const u8) ?[]const u8 = null,
    rgb8_png: ?*const fn (*const anyopaque, []const u8) ?[]const u8 = null,
    png: ?*const fn (*const anyopaque, []const u8) ?[]const u8 = null,
};
pub const HorizontalBands = @import("horizontal_bands.zig");
pub const HardStop = enum { color_toward_top_left, color_toward_top_right };
pub const DiagonalInk = union(enum) { current, rgba: [4]u8 };
pub const ObservedRamp = @import("observed_horizontal_ramp.zig");
pub const Decl = struct {
    raw: []const u8,
    external_root: ?[]const u8 = null,
    unavailable: ?MissingStatus = null,
    /// Computed URL retained; no archive response or nonpaint proof yet.
    pending_placement: bool = false,
    hosted_svg: ?[]const u8 = null,
    hosted_rgb8_png: ?[]const u8 = null,
    hosted_png: ?[]const u8 = null,
    hard_stops: ?[2]HardStop = null,
    conic: ?Conic.Gradient = null,
    layered: ?Layered.Gradients = null,
    tiled_sizes: ?[2]Layered.Tile = null,
    horizontal: union(enum) {
        untyped,
        image: HorizontalBands.Bands,
        observed_ramp: ObservedRamp.Ramp,
        position: HorizontalBands.Position,
        diagonal_authored,
        diagonal_computed: *const DiagonalLinear.Gradient,
        uniform_image: [4]u8,
        uniform_tile_size: UniformTile.Size,
    } = .untyped,
    repeating_diagonal_315: ?DiagonalInk = null,
};
pub const ws = " \r\n\t\x0c";
pub const Fault = error{UnsupportedBackgroundImage};
pub const Source = struct { svg_data: []const u8, bottom: ?[4]u8 = null };

pub fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, ws);
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
pub fn none(raw: Decl) bool {
    return eq(trim(raw.raw), "none");
}
fn split(raw: *[]const u8) Fault!?[]const u8 {
    if (raw.len == 0) return null;
    const bytes = raw.*;
    var start: usize = 0;
    var depth: u8 = 0;
    var quote: ?u8 = null;
    while (start < bytes.len) : (start += 1) {
        const value = bytes[start];
        if (value == '\\' or value == 0) return error.UnsupportedBackgroundImage;
        if (quote) |q| {
            if (value == q) quote = null;
            continue;
        }
        switch (value) {
            '\'', '"' => quote = value,
            '(' => {
                if (depth == 8) return error.UnsupportedBackgroundImage;
                depth += 1;
            },
            ')' => {
                if (depth == 0) return error.UnsupportedBackgroundImage;
                depth -= 1;
            },
            ',' => if (depth == 0) {
                const part = trim(bytes[0..start]);
                raw.* = bytes[start + 1 ..];
                if (part.len == 0 or trim(raw.*).len == 0) return error.UnsupportedBackgroundImage;
                return part;
            },
            else => {},
        }
    }
    if (depth != 0 or quote != null) return error.UnsupportedBackgroundImage;
    raw.* = "";
    const part = trim(bytes);
    return if (part.len == 0) error.UnsupportedBackgroundImage else part;
}
pub fn first(raw: []const u8) Fault![]const u8 {
    var iterator = raw;
    return (try split(&iterator)) orelse error.UnsupportedBackgroundImage;
}
pub fn last(raw: []const u8, expected: usize) Fault!?[]const u8 {
    var iterator = raw;
    var count: usize = 0;
    var out: ?[]const u8 = null;
    while (try split(&iterator)) |part| {
        count += 1;
        if (count > expected) return error.UnsupportedBackgroundImage;
        out = part;
    }
    return if (count == expected) out else null;
}

fn argument(raw: []const u8, function: []const u8) Fault![]const u8 {
    if (raw.len <= function.len + 2 or !eq(raw[0..function.len], function) or raw[function.len] != '(' or raw[raw.len - 1] != ')') return error.UnsupportedBackgroundImage;
    return trim(raw[function.len + 1 .. raw.len - 1]);
}

/// Closed, hierarchical same-origin root paths. No fragment, query,
/// percent encoding, network-path reference, or navigation resolution.
pub fn rootResourcePath(path: []const u8) bool {
    if (path.len < 2 or path.len > 512 or path[0] != '/') return false;
    var parts = std.mem.splitScalar(u8, path[1..], '/');
    while (parts.next()) |segment| {
        if (segment.len == 0 or std.mem.eql(u8, segment, ".") or std.mem.eql(u8, segment, "..")) return false;
        for (segment) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '.' and byte != '-' and byte != '_') return false;
    }
    return true;
}

fn rootImage(raw: []const u8) ?[]const u8 {
    var rest = raw;
    const token = (split(&rest) catch return null) orelse return null;
    if (rest.len != 0) return null;
    var path = argument(token, "url") catch return null;
    if (path.len > 1 and (path[0] == '\'' or path[0] == '"')) {
        if (path[path.len - 1] != path[0]) return null;
        path = path[1 .. path.len - 1];
    }
    return if (rootResourcePath(path)) path else null;
}

pub const HostedShorthand = struct {
    color: []const u8,
    image: []const u8,
    position: ?[]const u8,
    repeat: ?[]const u8,
    size: ?[]const u8,
};

/// One layer, optional independent solid color, root-relative URL, up to
/// two adjacent position tokens, optional slash size, and terminal repeat. Every
/// slice is from the original stylesheet and the URL still needs its
/// separately authenticated offline status at computed-value time.
pub fn hostedShorthand(raw: []const u8) Fault!?HostedShorthand {
    if (raw.len > 4096) return error.UnsupportedBackgroundImage;
    if (std.ascii.findIgnoreCase(raw, "url(") == null) return null;
    const slash = try sizeSlash(raw);
    const before = raw[0 .. slash orelse raw.len];
    var tokens: @import("visual_values.zig").Tokens = .{ .raw = before };
    const first_token = (tokens.next() catch return error.UnsupportedBackgroundImage) orelse return null;
    var color: []const u8 = "transparent";
    const image = if (rootImage(first_token) != null)
        first_token
    else next: {
        const second = (tokens.next() catch return error.UnsupportedBackgroundImage) orelse return null;
        if (rootImage(second) == null) return null;
        if (Color.specified(first_token) != .valid or Color.paintSolidBackground(first_token, .{}) == null)
            return error.UnsupportedBackgroundImage;
        color = first_token;
        break :next second;
    };
    var start: usize = 0;
    var end: usize = 0;
    var count: usize = 0;
    var repeat: ?[]const u8 = null;
    while (tokens.next() catch return error.UnsupportedBackgroundImage) |part| {
        if (repeat != null) return error.UnsupportedBackgroundImage;
        if (eq(part, "no-repeat") or eq(part, "repeat")) {
            repeat = part;
            continue;
        }
        if (count == 2) return error.UnsupportedBackgroundImage;
        const offset = @intFromPtr(part.ptr) - @intFromPtr(raw.ptr);
        if (count == 0) start = offset;
        end = offset + part.len;
        count += 1;
    }
    const position = if (end == 0) null else raw[start..end];
    if (position) |pos| _ = try declaration("background-position", pos);
    var size: ?[]const u8 = null;
    if (slash) |at| {
        if (position == null or repeat != null) return error.UnsupportedBackgroundImage;
        const after = raw[at + 1 ..];
        var parts: @import("visual_values.zig").Tokens = .{ .raw = after };
        const w = (parts.next() catch return error.UnsupportedBackgroundImage) orelse return error.UnsupportedBackgroundImage;
        if (repeatToken(w)) return error.UnsupportedBackgroundImage;
        var last_size = w;
        if (parts.next() catch return error.UnsupportedBackgroundImage) |h| {
            if (repeatToken(h)) {
                repeat = h;
            } else {
                last_size = h;
                if (parts.next() catch return error.UnsupportedBackgroundImage) |r| {
                    if (!repeatToken(r)) return error.UnsupportedBackgroundImage;
                    repeat = r;
                }
            }
        }
        if ((parts.next() catch return error.UnsupportedBackgroundImage) != null) return error.UnsupportedBackgroundImage;
        const size_end = @intFromPtr(last_size.ptr) - @intFromPtr(w.ptr) + last_size.len;
        size = w.ptr[0..size_end];
        _ = try declaration("background-size", size.?);
    }
    return .{ .color = color, .image = image, .position = position, .repeat = repeat, .size = size };
}

fn repeatToken(token: []const u8) bool {
    return eq(token, "repeat") or eq(token, "no-repeat");
}

/// Only slash at top level separates the two property components. URL
/// slashes and modern color alpha don't affect the shorthand grammar.
fn sizeSlash(raw: []const u8) Fault!?usize {
    var quote: u8 = 0;
    var depth: usize = 0;
    var slash: ?usize = null;
    for (raw, 0..) |ch, at| {
        if (ch == '\\' or ch == 0) return error.UnsupportedBackgroundImage;
        if (quote != 0) {
            if (quote == ch) quote = 0;
            continue;
        }
        switch (ch) {
            '\'', '"' => quote = ch,
            '(' => depth += 1,
            ')' => {
                if (depth == 0) return error.UnsupportedBackgroundImage;
                depth -= 1;
            },
            '/' => if (depth == 0) {
                if (at + 1 < raw.len and raw[at + 1] == '*') return error.UnsupportedBackgroundImage;
                if (slash != null) return error.UnsupportedBackgroundImage;
                slash = at;
            },
            else => {},
        }
    }
    if (quote != 0 or depth != 0) return error.UnsupportedBackgroundImage;
    return slash;
}

/// Missing image is not CSS 'none': the winning URL remains inspectable,
/// but paints no image in this particular authenticated capture.
pub fn paints(decl: Decl) bool {
    return decl.unavailable == null and !none(decl);
}

/// The two stock arrow tiles are true CSS hard-stop gradients. Keep
/// their authored declaration and distinct direction/stop ordering.
fn halfStop(raw: []const u8, name: []const u8) bool {
    var parts = std.mem.tokenizeAny(u8, raw, ws);
    const color = parts.next() orelse return false;
    const stop = parts.next() orelse return false;
    if (!eq(color, name) or parts.next() != null or !std.mem.endsWith(u8, stop, "%")) return false;
    return (F.number(stop[0 .. stop.len - 1]) orelse return false) == 50;
}

fn hardStop(raw: []const u8) Fault!HardStop {
    var inner = try argument(raw, "linear-gradient");
    const angle = (try split(&inner)) orelse return error.UnsupportedBackgroundImage;
    if (!std.ascii.endsWithIgnoreCase(angle, "deg")) return error.UnsupportedBackgroundImage;
    const deg = F.number(angle[0 .. angle.len - 3]) orelse return error.UnsupportedBackgroundImage;
    const first_stop = (try split(&inner)) orelse return error.UnsupportedBackgroundImage;
    const last_stop = (try split(&inner)) orelse return error.UnsupportedBackgroundImage;
    if (inner.len != 0) return error.UnsupportedBackgroundImage;
    if (deg == 45 and halfStop(first_stop, "transparent") and halfStop(last_stop, "currentcolor"))
        return .color_toward_top_right;
    if (deg == 135 and halfStop(first_stop, "currentcolor") and halfStop(last_stop, "transparent"))
        return .color_toward_top_left;
    return error.UnsupportedBackgroundImage;
}

fn hardStopPair(raw: []const u8) Fault![2]HardStop {
    var rest = raw;
    const a = try hardStop((try split(&rest)) orelse return error.UnsupportedBackgroundImage);
    const b = try hardStop((try split(&rest)) orelse return error.UnsupportedBackgroundImage);
    if (rest.len != 0 or a == b) return error.UnsupportedBackgroundImage;
    return .{ a, b };
}

/// Split bounded positional/size/repeat CSS lists while retaining authored
/// layer count. One item repeats for two layers, per CSS Backgrounds 3.
pub fn pair(raw: []const u8) Fault![2][]const u8 {
    var rest = raw;
    const left = (try split(&rest)) orelse return error.UnsupportedBackgroundImage;
    const right = (try split(&rest)) orelse left;
    if (rest.len != 0) return error.UnsupportedBackgroundImage;
    return .{ left, right };
}

fn solidStop(raw: []const u8) Fault![4]u8 {
    if (Color.paintSolidBackground(raw, .{})) |v| return v;
    const split_at = std.mem.lastIndexOfAny(u8, raw, ws) orelse return error.UnsupportedBackgroundImage;
    const at = trim(raw[split_at..]);
    if (!std.mem.eql(u8, at, "0") and !std.mem.eql(u8, at, "0%") and !std.mem.eql(u8, at, "100%"))
        return error.UnsupportedBackgroundImage;
    return Color.paintSolidBackground(trim(raw[0..split_at]), .{}) orelse error.UnsupportedBackgroundImage;
}

fn solidGradient(raw: []const u8) Fault![4]u8 {
    var args = try argument(raw, "linear-gradient");
    var left = (try split(&args)) orelse return error.UnsupportedBackgroundImage;
    // Angle or valid cardinal direction may precede the two stops.
    if (std.mem.endsWith(u8, left, "deg") and F.number(left[0 .. left.len - 3]) != null or
        eq(left, "to top") or eq(left, "to bottom") or eq(left, "to left") or eq(left, "to right"))
        left = (try split(&args)) orelse return error.UnsupportedBackgroundImage;
    const l = try solidStop(left);
    const r = try solidStop((try split(&args)) orelse return error.UnsupportedBackgroundImage);
    if (args.len != 0 or l[3] != 255 or !std.mem.eql(u8, &l, &r)) return error.UnsupportedBackgroundImage;
    return l;
}
pub fn source(input: []const u8) Fault!?Source {
    if (input.len > 4096) return error.UnsupportedBackgroundImage;
    if (eq(trim(input), "none")) return null;
    var rest = input;
    const token = (try split(&rest)) orelse return error.UnsupportedBackgroundImage;
    var uri = try argument(token, "url");
    if (uri.len > 1 and (uri[0] == '\'' or uri[0] == '"')) {
        if (uri[uri.len - 1] != uri[0]) return error.UnsupportedBackgroundImage;
        uri = uri[1 .. uri.len - 1];
    }
    const first_comma = std.mem.indexOfScalar(u8, uri, ',') orelse return error.UnsupportedBackgroundImage;
    const mime = uri[0..first_comma];
    if (!eq(mime, "data:image/svg+xml") and !eq(mime, "data:image/svg+xml;charset=utf-8"))
        return error.UnsupportedBackgroundImage;
    const data = uri[first_comma + 1 ..];
    if (data.len == 0) return error.UnsupportedBackgroundImage;
    var result: Source = .{ .svg_data = data };
    if (try split(&rest)) |layer| result.bottom = try solidGradient(layer);
    if (rest.len != 0) return error.UnsupportedBackgroundImage;
    return result;
}
pub const positionAxes = cssom.splitBackgroundPosition;

const Stop = struct { ink: DiagonalInk, raw_ink: []const u8, first: []const u8, last: ?[]const u8 };

fn diagonalStop(raw: []const u8) Fault!Stop {
    var tokens: @import("visual_values.zig").Tokens = .{ .raw = raw };
    const tint = (tokens.next() catch return error.UnsupportedBackgroundImage) orelse return error.UnsupportedBackgroundImage;
    const first_distance = (tokens.next() catch return error.UnsupportedBackgroundImage) orelse return error.UnsupportedBackgroundImage;
    const last_distance = tokens.next() catch return error.UnsupportedBackgroundImage;
    if ((tokens.next() catch return error.UnsupportedBackgroundImage) != null) return error.UnsupportedBackgroundImage;
    return .{
        .ink = if (eq(tint, "currentcolor")) .current else .{ .rgba = Color.paintSdrSample(tint, .{}) orelse return error.UnsupportedBackgroundImage },
        .raw_ink = tint,
        .first = first_distance,
        .last = last_distance,
    };
}

fn distance(raw: []const u8, kind: enum { zero, one_px, half_percent }) bool {
    const suffix = if (kind == .half_percent) "%" else "px";
    const n = if (raw.len > suffix.len and std.ascii.endsWithIgnoreCase(raw, suffix))
        F.number(raw[0 .. raw.len - suffix.len])
    else if (kind == .zero)
        F.number(raw)
    else
        null;
    const exact: f64 = switch (kind) {
        .zero => 0,
        .one_px => 1,
        .half_percent => 50,
    };
    return (n orelse return false) == exact;
}

/// The backward zero is fixed up to the previous one-pixel stop. Both
/// authored stop-list forms preserve the exact same hard step and period.
pub fn repeatingDiagonal315(raw: []const u8) Fault!DiagonalInk {
    var args = try argument(raw, "repeating-linear-gradient");
    const angle = (try split(&args)) orelse return error.UnsupportedBackgroundImage;
    if (angle.len <= 3 or !std.ascii.endsWithIgnoreCase(angle, "deg") or
        (F.number(angle[0 .. angle.len - 3]) orelse return error.UnsupportedBackgroundImage) != 315)
        return error.UnsupportedBackgroundImage;
    const begin = try diagonalStop((try split(&args)) orelse return error.UnsupportedBackgroundImage);
    if (!distance(begin.first, .zero)) return error.UnsupportedBackgroundImage;
    if (begin.last) |until| {
        const clear = try diagonalStop((try split(&args)) orelse return error.UnsupportedBackgroundImage);
        if (!distance(until, .one_px) or clear.ink != .rgba or clear.ink.rgba[3] != 0 or !distance(clear.first, .zero) or
            !distance(clear.last orelse return error.UnsupportedBackgroundImage, .half_percent) or args.len != 0)
            return error.UnsupportedBackgroundImage;
    } else {
        const edge = try diagonalStop((try split(&args)) orelse return error.UnsupportedBackgroundImage);
        const clear = try diagonalStop((try split(&args)) orelse return error.UnsupportedBackgroundImage);
        const period = try diagonalStop((try split(&args)) orelse return error.UnsupportedBackgroundImage);
        if (!eq(begin.raw_ink, edge.raw_ink) or !std.meta.eql(begin.ink, edge.ink) or !distance(edge.first, .one_px) or edge.last != null or
            clear.ink != .rgba or clear.ink.rgba[3] != 0 or !distance(clear.first, .zero) or clear.last != null or
            period.ink != .rgba or period.ink.rgba[3] != 0 or !distance(period.first, .half_percent) or period.last != null or args.len != 0)
            return error.UnsupportedBackgroundImage;
    }
    return begin.ink;
}

/// Only a resolved by-value recipe can outlive the resolver scratch buffer.
pub fn ownedHorizontalDeclaration(name: []const u8, value: []const u8) Fault!Decl {
    if (eq(name, "background-image")) return .{ .raw = "", .horizontal = .{ .image = HorizontalBands.parse(value) catch return error.UnsupportedBackgroundImage } };
    if (eq(name, "background-position")) return .{ .raw = "", .horizontal = .{ .position = HorizontalBands.parsePosition(value) catch return error.UnsupportedBackgroundImage } };
    return error.UnsupportedBackgroundImage;
}
/// One non-repeating opaque constant image. This is still a background
/// image, not a background-color override. No alpha, currentColor, color
/// environment, overlapping layers or stop interpolation escapes this proof.
pub const UniformTile = struct {
    pub const Size = struct { width: u32, height: u32 };

    pub fn hasLineUnits(raw: []const u8) bool {
        var tokens = std.mem.tokenizeAny(u8, raw, ws);
        return while (tokens.next()) |token| {
            if (F.lineUnitSuffix(token)) break true;
        } else false;
    }

    pub fn size(raw: []const u8, em: f64, rem: f64, scope: F.LineUnits.Scope) F.ExpressionError!Size {
        var tokens = std.mem.tokenizeAny(u8, raw, ws);
        const w = tokens.next() orelse return error.InvalidSyntax;
        const h = tokens.next() orelse return error.InvalidSyntax;
        if (tokens.next() != null) return error.InvalidSyntax;
        return .{ .width = try axis(w, em, rem, scope), .height = try axis(h, em, rem, scope) };
    }

    fn axis(raw: []const u8, em: f64, rem: f64, scope: F.LineUnits.Scope) F.ExpressionError!u32 {
        // No percentages, ambiguous auto/cover or CSS math token splitting.
        if (!F.lineUnitSuffix(raw) and
            !(raw.len > 2 and std.ascii.endsWithIgnoreCase(raw, "px") and F.number(raw[0 .. raw.len - 2]) != null) and
            !std.mem.eql(u8, raw, "0")) return error.UnsupportedSyntax;
        const term = try F.parseFontSizeWithLineUnits(raw, scope);
        const px = try term.evaluate(.{ .parent_font_px = em, .root_font_px = rem });
        // Only exact whole-device-independent pixels chosen for this initial
        // integer DPR1 paint path; layout and CSS never snap a fraction here.
        if (px != @floor(px) or px > 8192) return error.UnsupportedSyntax;
        return @intFromFloat(px);
    }

    fn ink(raw: []const u8) Fault!u24 {
        // CSS named colors are resolved independently of the text's color
        // and host scheme. The generic data-image path keeps its own rules.
        return @import("named_colors.zig").lookup(trim(raw)) orelse error.UnsupportedBackgroundImage;
    }

    pub fn color(raw: []const u8) Fault![4]u8 {
        var terms = try argument(trim(raw), "linear-gradient");
        const a = try ink((try split(&terms)) orelse return error.UnsupportedBackgroundImage);
        const b = try ink((try split(&terms)) orelse return error.UnsupportedBackgroundImage);
        if (terms.len != 0 or a != b) return error.UnsupportedBackgroundImage;
        return .{ @truncate(a >> 16), @truncate(a >> 8), @truncate(a), 255 };
    }

    /// The ordinary clip/positioning origins coincide when the actual
    /// border is absent. Default position is 0% 0%; one explicit tile wins.
    pub fn clip(tile: Size, area: Size) Size {
        return .{ .width = @min(tile.width, area.width), .height = @min(tile.height, area.height) };
    }
};

pub fn declaration(name: []const u8, raw: []const u8) Fault!Decl {
    if (eq(name, "background-size")) {
        if (Layered.sizes(raw)) |tiles| return .{ .raw = raw, .tiled_sizes = tiles } else |_| {}
    }
    if (eq(name, "background-image")) {
        if (raw.len > 4096) return error.UnsupportedBackgroundImage;
        if (UniformTile.color(raw)) |rgb| return .{ .raw = raw, .horizontal = .{ .uniform_image = rgb } } else |_| {}
        if (Layered.candidate(raw)) return .{ .raw = raw, .layered = Layered.parse(raw) catch return error.UnsupportedBackgroundImage };
        if (rootImage(raw)) |path| return .{ .raw = raw, .external_root = path };
        if (Conic.candidate(raw))
            return .{ .raw = raw, .conic = Conic.parse(raw) catch return error.UnsupportedBackgroundImage };
        if (hardStopPair(raw)) |stops| return .{ .raw = raw, .hard_stops = stops } else |_| {}
        if (DiagonalLinear.candidate(raw)) {
            _ = DiagonalLinear.parse(raw) catch return error.UnsupportedBackgroundImage;
            return .{ .raw = raw, .horizontal = .diagonal_authored };
        }
        if (repeatingDiagonal315(raw)) |ink| return .{ .raw = raw, .repeating_diagonal_315 = ink } else |_| {}
        if (ownedHorizontalDeclaration(name, raw)) |typed| return typed else |_| {}
        _ = try source(raw);
    } else if (cssom.specified(name, raw) != .valid) {
        if (ownedHorizontalDeclaration(name, raw)) |typed| return typed else |_| {}
        return error.UnsupportedBackgroundImage;
    }
    return .{ .raw = raw };
}

test "data SVG syntax has no fetch path and rejects non-solid second images" {
    try std.testing.expect((try source("none")) == null);
    const src = (try source("url(\"data:image/svg+xml;charset=utf-8,%3Csvg%3E%3C/svg%3E\"),linear-gradient(180deg,#fff 0,#fff)")).?;
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, src.bottom.?);
    try std.testing.expectError(error.UnsupportedBackgroundImage, source("url(https://example.com/paint.svg)"));
    try std.testing.expectError(error.UnsupportedBackgroundImage, source("url(data:image/svg+xml,%3Csvg%3E%3C/svg%3E),linear-gradient(red,blue)"));
}

test "hard-stop pair keeps typed directions and full authored gradient, not an unavailable URL" {
    const raw = "linear-gradient(45deg, transparent 50%, currentColor 50%), linear-gradient(135deg, currentColor 50%, transparent 50%)";
    const paint = try declaration("background-image", raw);
    try std.testing.expectEqualStrings(raw, paint.raw);
    try std.testing.expectEqual([2]HardStop{ .color_toward_top_right, .color_toward_top_left }, paint.hard_stops.?);
    try std.testing.expect(paint.external_root == null and paint.unavailable == null and paints(paint));
    try std.testing.expectError(error.UnsupportedBackgroundImage, declaration("background-image", "linear-gradient(45deg,transparent 40%,currentColor 50%),linear-gradient(135deg,currentColor 50%,transparent 50%)"));
    try std.testing.expectError(error.UnsupportedBackgroundImage, declaration("background-image", "linear-gradient(45deg,transparent 50%,currentColor 50%),linear-gradient(45deg,transparent 50%,currentColor 50%)"));
}
test "single external background shorthand keeps image position slash sizing and repeat" {
    const actual = (try hostedShorthand("#fff url(\"/images/icon.svg\") 50%/20px 20px no-repeat")).?;
    try std.testing.expectEqualStrings("#fff", actual.color);
    try std.testing.expectEqualStrings("url(\"/images/icon.svg\")", actual.image);
    try std.testing.expectEqualStrings("50%", actual.position.?);
    try std.testing.expectEqualStrings("20px 20px", actual.size.?);
    try std.testing.expectEqualStrings("no-repeat", actual.repeat.?);
    const auto = (try hostedShorthand("rgb(255 0 0 / 1) url(/images/icon.svg) center / auto")).?;
    try std.testing.expectEqualStrings("auto", auto.size.?);
    for ([_][]const u8{ "url(/images/icon.svg)/20px", "url(/images/icon.svg) center/20px/20px", "url(/images/icon.svg) center/-20px", "url(/images/icon.svg) center / no-repeat", "url(/images/icon.svg) center/20px,none" }) |raw|
        try std.testing.expectError(error.UnsupportedBackgroundImage, hostedShorthand(raw));
}

test "repeating diagonal retains exact hard stops and computed tile ink" {
    const single = try declaration("background-image", "repeating-linear-gradient(315deg,currentColor 0,currentColor 1px,transparent 0,transparent 50%)");
    try std.testing.expect(single.repeating_diagonal_315.? == .current);
    const two = try declaration("background-image", "repeating-linear-gradient(315deg,#f008 0 1px,#0000 0 50%)");
    try std.testing.expectEqual(@as(u8, 136), two.repeating_diagonal_315.?.rgba[3]);
    try std.testing.expectError(error.UnsupportedBackgroundImage, declaration("background-image", "repeating-linear-gradient(45deg,red 0 1px,#0000 0 50%)"));
    try std.testing.expectError(error.UnsupportedBackgroundImage, declaration("background-image", "repeating-linear-gradient(315deg,red 0 2px,#0000 0 50%)"));
    try std.testing.expectError(error.UnsupportedBackgroundImage, declaration("background-image", "repeating-linear-gradient(315deg,red 2.5px,blue 2.5px,blue 3.5px,#0000 3.5px,#0000 6.5px)"));
}

test "one opaque named-gradient tile preserves actual color, size and clip" {
    try std.testing.expectEqual([4]u8{ 0, 128, 0, 255 }, try UniformTile.color("linear-gradient(green,GREEN)"));
    for ([_][]const u8{ "linear-gradient(green,red)", "linear-gradient(currentColor,currentColor)", "linear-gradient(transparent,transparent)", "linear-gradient(green,green),url(/a.svg)" }) |raw|
        try std.testing.expectError(error.UnsupportedBackgroundImage, UniformTile.color(raw));
    const selected: F.LineUnits = .{ .local_px = 20, .root_px = 30 };
    const known: F.LineUnits.Scope = .{ .winning = &selected };
    try std.testing.expectEqual(UniformTile.Size{ .width = 15, .height = 40 }, try UniformTile.size(".5rlh 2lh", 16, 16, known));
    try std.testing.expectEqual(UniformTile.Size{ .width = 15, .height = 30 }, UniformTile.clip(.{ .width = 15, .height = 40 }, .{ .width = 38, .height = 30 }));
    try std.testing.expectError(error.UnsupportedSyntax, UniformTile.size("15px .125lh", 16, 16, known));
    try std.testing.expectError(error.UnsupportedSyntax, UniformTile.size("15% 10px", 16, 16, known));
}
