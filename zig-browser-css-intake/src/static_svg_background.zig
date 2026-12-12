//! Closed SVG data/hosted images and their CSS background geometry.
const std = @import("std");
const cascade = @import("cascade");
const svg = @import("svg_symbols.zig");
const coverage = @import("svg_path_coverage.zig");
const layout = @import("layout");
const B = cascade.StaticBackground;

pub const Result = struct {
    picture: svg.Picture,
    rect: layout.Rect,
    bottom: ?cascade.Color,
    vertical: ?layout.VerticalGeometry = null,
};

const Error = error{UnsupportedBackgroundSvg};
const Attribute = struct { name: []const u8, value: []const u8 };
const Tag = struct {
    attrs: [12]Attribute = undefined,
    len: usize = 0,
    self_closing: bool = false,
    pub fn attr(t: *const Tag, name: []const u8) ?[]const u8 {
        for (t.attrs[0..t.len]) |a| if (std.mem.eql(u8, a.name, name)) return a.value;
        return null;
    }
};

fn isSpace(c: u8) bool {
    return std.mem.indexOfScalar(u8, B.ws, c) != null;
}
fn isName(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '-' or c == ':';
}
fn readTag(rest: *[]const u8, name: []const u8) Error!Tag {
    const raw = B.trim(rest.*);
    if (raw.len <= name.len + 1 or raw[0] != '<' or !std.mem.eql(u8, raw[1 .. name.len + 1], name)) return error.UnsupportedBackgroundSvg;
    var i = name.len + 1;
    var tag: Tag = .{};
    while (i < raw.len) {
        const before = i;
        while (i < raw.len and isSpace(raw[i])) i += 1;
        if (i == raw.len) return error.UnsupportedBackgroundSvg;
        if (raw[i] == '>' or std.mem.startsWith(u8, raw[i..], "/>")) {
            tag.self_closing = raw[i] == '/';
            rest.* = raw[i + 1 + @as(usize, @intFromBool(tag.self_closing)) ..];
            return tag;
        }
        if (i == before or tag.len == tag.attrs.len) return error.UnsupportedBackgroundSvg;
        const start = i;
        while (i < raw.len and isName(raw[i])) i += 1;
        if (i == start) return error.UnsupportedBackgroundSvg;
        const field = raw[start..i];
        if (tag.attr(field) != null) return error.UnsupportedBackgroundSvg;
        while (i < raw.len and isSpace(raw[i])) i += 1;
        if (i == raw.len or raw[i] != '=') return error.UnsupportedBackgroundSvg;
        i += 1;
        while (i < raw.len and isSpace(raw[i])) i += 1;
        if (i == raw.len or (raw[i] != '\'' and raw[i] != '"')) return error.UnsupportedBackgroundSvg;
        const quote = raw[i];
        i += 1;
        const value_start = i;
        while (i < raw.len and raw[i] != quote) : (i += 1) {
            if (raw[i] == '<' or raw[i] == '&' or raw[i] > 0x7e) return error.UnsupportedBackgroundSvg;
        }
        if (i == raw.len) return error.UnsupportedBackgroundSvg;
        tag.attrs[tag.len] = .{ .name = field, .value = raw[value_start..i] };
        tag.len += 1;
        i += 1;
    }
    return error.UnsupportedBackgroundSvg;
}

fn decode(encoded: []const u8, out: []u8) Error![]const u8 {
    var src: usize = 0;
    var used: usize = 0;
    while (src < encoded.len) : (src += 1) {
        if (used == out.len) return error.UnsupportedBackgroundSvg;
        var byte = encoded[src];
        if (byte == '%') {
            if (src + 2 >= encoded.len) return error.UnsupportedBackgroundSvg;
            const a = std.fmt.charToDigit(encoded[src + 1], 16) catch return error.UnsupportedBackgroundSvg;
            const b = std.fmt.charToDigit(encoded[src + 2], 16) catch return error.UnsupportedBackgroundSvg;
            byte = a * 16 + b;
            src += 2;
        } else if (byte == '#' or byte == '\\') {
            return error.UnsupportedBackgroundSvg;
        }
        if ((byte < 0x20 and !isSpace(byte)) or byte > 0x7e) return error.UnsupportedBackgroundSvg;
        out[used] = byte;
        used += 1;
    }
    return out[0..used];
}

pub const Intrinsic = struct {
    picture: svg.Picture,
    width: f64,
    height: f64,
    /// The native compositor extent is not necessarily an authored viewBox.
    /// With no viewBox the SVG initial transform maps one user unit to one
    /// CSS px; this lease is only valid at the exact intrinsic tile size.
    coordinates: enum { authored_view_box, initial_intrinsic_viewport } = .authored_view_box,
    dimensions_present: bool = true,
};
fn dimension(raw: []const u8) Error!f64 {
    const n = std.fmt.parseFloat(f64, B.trim(raw)) catch return error.UnsupportedBackgroundSvg;
    if (!std.math.isFinite(n) or n <= 0 or n > 1024) return error.UnsupportedBackgroundSvg;
    return n;
}
fn readSvg(encoded: []const u8, scratch: []u8) !Intrinsic {
    var raw = try decode(encoded, scratch);
    const host = try readTag(&raw, "svg");
    if (host.self_closing or host.len != 4 or !std.mem.eql(u8, host.attr("xmlns") orelse "", "http://www.w3.org/2000/svg")) return error.UnsupportedBackgroundSvg;
    const width = try dimension(host.attr("width") orelse return error.UnsupportedBackgroundSvg);
    const height = try dimension(host.attr("height") orelse return error.UnsupportedBackgroundSvg);
    var picture: svg.Picture = .{ .view_box = try svg.viewBox(host.attr("viewBox") orelse return error.UnsupportedBackgroundSvg) };
    const path = try readTag(&raw, "path");
    if (!path.self_closing or !std.mem.eql(u8, B.trim(raw), "</svg>") or path.len != 2) return error.UnsupportedBackgroundSvg;
    const data = path.attr("d") orelse return error.UnsupportedBackgroundSvg;
    try svg.validatePath(data);
    const paint = try svg.optionalPaint(path.attr("fill") orelse return error.UnsupportedBackgroundSvg);
    // currentColor inside an SVG image must not borrow its HTML host.
    if (paint != .rgb) return error.UnsupportedBackgroundSvg;
    picture.paths[0] = .{ .data = data, .rule = .nonzero, .paint = paint.rgb };
    picture.count = 1;
    return .{ .picture = picture, .width = width, .height = height };
}

pub const ExpectedDimensions = struct { width: f64, height: f64 };

const ClassFill = struct { name: []const u8, fill: svg.Paint };

fn localClass(name: []const u8) bool {
    if (name.len == 0 or name.len > 64 or !(std.ascii.isAlphabetic(name[0]) or name[0] == '_')) return false;
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return false;
    return true;
}

/// Parse only a leading list of equally specific, simple .class selectors.
/// Nothing read here is re-emitted as CSS/XML; only typed path paint survives.
fn hostedClassFills(raw: *[]const u8, fills: *[8]ClassFill) ![]const ClassFill {
    raw.* = B.trim(raw.*);
    if (!std.mem.startsWith(u8, raw.*, "<style>")) return fills[0..0];
    const start = raw.*["<style>".len..];
    const end = std.mem.indexOf(u8, start, "</style>") orelse return error.UnsupportedBackgroundSvg;
    raw.* = start[end + "</style>".len ..];
    var css = B.trim(start[0..end]);
    var n: usize = 0;
    while (css.len != 0) {
        if (n == fills.len or css[0] != '.') return error.UnsupportedBackgroundSvg;
        const brace = std.mem.indexOfScalar(u8, css, '{') orelse return error.UnsupportedBackgroundSvg;
        if (brace < 2) return error.UnsupportedBackgroundSvg;
        const name = B.trim(css[1..brace]);
        if (!localClass(name)) return error.UnsupportedBackgroundSvg;
        const tail = css[brace + 1 ..];
        const close = std.mem.indexOfScalar(u8, tail, '}') orelse return error.UnsupportedBackgroundSvg;
        const declaration = B.trim(tail[0..close]);
        const colon = std.mem.indexOfScalar(u8, declaration, ':') orelse return error.UnsupportedBackgroundSvg;
        if (!std.mem.eql(u8, B.trim(declaration[0..colon]), "fill")) return error.UnsupportedBackgroundSvg;
        var color = B.trim(declaration[colon + 1 ..]);
        if (std.mem.endsWith(u8, color, ";")) color = B.trim(color[0 .. color.len - 1]);
        // Only literal SVG colors; no contextual colors, escapes, CSS-wide
        // substitution, or importance cascade in the closed subset.
        if (!std.ascii.eqlIgnoreCase(color, "none")) {
            if (color.len != 4 and color.len != 7) return error.UnsupportedBackgroundSvg;
            if (color[0] != '#') return error.UnsupportedBackgroundSvg;
            for (color[1..]) |byte| _ = std.fmt.charToDigit(byte, 16) catch return error.UnsupportedBackgroundSvg;
        }
        fills[n] = .{ .name = name, .fill = try svg.optionalPaint(color) };
        n += 1;
        css = B.trim(tail[close + 1 ..]);
    }
    return fills[0..n];
}

/// Export metadata is inert in this filter-free, leaf-path-only XML subset.
fn verifyHostedMetadata(name: []const u8, value: []const u8) !void {
    if (std.mem.eql(u8, name, "xml:space")) {
        if (std.mem.eql(u8, value, "default") or std.mem.eql(u8, value, "preserve")) return;
    } else if (std.mem.eql(u8, name, "id")) {
        if (localClass(value)) return;
    } else if (std.mem.eql(u8, name, "version")) {
        if (std.mem.eql(u8, value, "1.0") or std.mem.eql(u8, value, "1.1")) return;
    } else if (std.mem.eql(u8, name, "x") or std.mem.eql(u8, name, "y")) {
        if (std.mem.eql(u8, value, "0")) return;
    } else if (std.mem.eql(u8, name, "style")) {
        const prefix = "enable-background:";
        if (std.mem.startsWith(u8, value, prefix)) {
            var declaration = B.trim(value[prefix.len..]);
            if (std.mem.endsWith(u8, declaration, ";")) declaration = B.trim(declaration[0 .. declaration.len - 1]);
            if (std.mem.eql(u8, declaration, "new") or std.mem.eql(u8, declaration, "accumulate")) return;
            if (std.mem.startsWith(u8, declaration, "new ")) {
                _ = try svg.viewBox(declaration["new ".len..]);
                return;
            }
        }
    }
    return error.UnsupportedBackgroundSvg;
}

/// Parse already authenticated raw bytes. Deliberately excludes external
/// references, arbitrary styles/scripts, transforms, strokes, groups, masks and clips.
/// Namespace, explicit attributes and a finite path grammar are all checked.
pub fn readHostedSvg(bytes: []const u8, expected: ?ExpectedDimensions) !Intrinsic {
    return readHostedSvgWithInitialColor(bytes, expected, null);
}

fn readHostedSvgWithInitialColor(bytes: []const u8, expected: ?ExpectedDimensions, initial_color: ?cascade.Color) !Intrinsic {
    return readHostedSvgResource(bytes, expected, initial_color, .require_author_view_box);
}

const ViewportSource = enum { require_author_view_box, allow_exact_intrinsic_viewport };

/// Already-authenticated static material, not a loader. The scoped owner
/// must rebind CSS used size and geometric aperture before actual paint.
pub fn readOwnedHostedSvg(bytes: []const u8) !Intrinsic {
    return readHostedSvgResource(bytes, null, null, .allow_exact_intrinsic_viewport);
}

fn rootCssPixels(authored: []const u8) Error!f64 {
    const token = B.trim(authored);
    const n = try dimension(if (std.ascii.endsWithIgnoreCase(token, "px")) token[0 .. token.len - 2] else token);
    if (n != @trunc(n)) return error.UnsupportedBackgroundSvg;
    return n;
}

noinline fn inkInsideInitialViewport(path: []const u8, width: f64, height: f64) Error!void {
    var scratch: [svg.max_path_segments]svg.PathSegment = undefined;
    const commands = svg.decodePath(path, &scratch) catch return error.UnsupportedBackgroundSvg;
    const ink = coverage.visualHull(commands) catch return error.UnsupportedBackgroundSvg;
    if (ink.left < 0 or ink.top < 0 or ink.right > width or ink.bottom > height or
        ink.left >= ink.right or ink.top >= ink.bottom) return error.UnsupportedBackgroundSvg;
}

const initial_fill: svg.Paint = .{ .rgb = .{ .r = 0, .g = 0, .b = 0 } };

/// A bounded ordinary CSS style-attribute subset for the existing hosted
/// leaf-path profile. Only inherited fill is admitted: the shell or any
/// other property cannot acquire new paint/network authority. A valid
/// inline declaration wins over presentation and the supported author
/// class declarations, which already reject importance.
fn hostedPathInlineFill(authored: []const u8, inherited_fill: svg.Paint) Error!?svg.Paint {
    if (authored.len > 128) return error.UnsupportedBackgroundSvg;
    var result: ?svg.Paint = null;
    var n: usize = 0;
    var declarations = std.mem.splitScalar(u8, authored, ';');
    while (declarations.next()) |raw| {
        const declaration = B.trim(raw);
        if (declaration.len == 0) continue;
        if (n == 4) return error.UnsupportedBackgroundSvg;
        n += 1;
        const colon = std.mem.indexOfScalar(u8, declaration, ':') orelse return error.UnsupportedBackgroundSvg;
        if (!std.ascii.eqlIgnoreCase(B.trim(declaration[0..colon]), "fill")) return error.UnsupportedBackgroundSvg;
        const value = B.trim(declaration[colon + 1 ..]);
        result = if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset"))
            inherited_fill
        else if (std.ascii.eqlIgnoreCase(value, "initial"))
            initial_fill
        else if (std.ascii.eqlIgnoreCase(value, "none") or std.ascii.eqlIgnoreCase(value, "currentcolor"))
            svg.optionalPaint(value) catch return error.UnsupportedBackgroundSvg
        else color: {
            // No functions, escapes, paint-server URLs, importance, CSS
            // variables or CSS-wide rollback in this bounded reader.
            if (value.len != 4 and value.len != 7) return error.UnsupportedBackgroundSvg;
            if (value[0] != '#') return error.UnsupportedBackgroundSvg;
            for (value[1..]) |c| _ = std.fmt.charToDigit(c, 16) catch return error.UnsupportedBackgroundSvg;
            break :color svg.optionalPaint(value) catch return error.UnsupportedBackgroundSvg;
        };
    }
    return result;
}

fn readHostedSvgResource(bytes: []const u8, expected: ?ExpectedDimensions, initial_color: ?cascade.Color, scope: ViewportSource) !Intrinsic {
    if (bytes.len == 0 or bytes.len > 8192) return error.UnsupportedBackgroundSvg;
    for (bytes) |c| if ((c < 0x20 and (c != ' ' and c != '\t' and c != '\n' and c != '\r')) or c > 0x7e) return error.UnsupportedBackgroundSvg;
    var raw = bytes;
    const host = try readTag(&raw, "svg");
    if (host.self_closing or !std.mem.eql(u8, host.attr("xmlns") orelse "", "http://www.w3.org/2000/svg"))
        return error.UnsupportedBackgroundSvg;
    for (host.attrs[0..host.len]) |attr| {
        const allowed = for ([_][]const u8{ "xmlns", "viewBox", "width", "height", "fill" }) |name| {
            if (std.mem.eql(u8, attr.name, name)) break true;
        } else false;
        if (!allowed) try verifyHostedMetadata(attr.name, attr.value);
    }
    const view = host.attr("viewBox");
    const natural_user_units = view == null;
    const w = host.attr("width");
    const h = host.attr("height");
    if ((w == null) != (h == null)) return error.UnsupportedBackgroundSvg;
    // This is the natural viewport's actual coordinate extent, not a
    // synthetic attribute. The affine placement is separately constrained
    // to exact identity scale once CSS supplies the used tile dimensions.
    const vb: svg.Band = if (view) |source| try svg.viewBox(source) else initial: {
        if (scope != .allow_exact_intrinsic_viewport or w == null or h == null) return error.UnsupportedBackgroundSvg;
        break :initial .{ .x = 0, .y = 0, .width = try rootCssPixels(w.?), .height = try rootCssPixels(h.?) };
    };
    const width = if (natural_user_units) vb.width else if (w) |v| try dimension(v) else vb.width;
    const height = if (natural_user_units) vb.height else if (h) |v| try dimension(v) else vb.height;
    if (expected) |wanted| {
        if (w == null or width != wanted.width or height != wanted.height) return error.UnsupportedBackgroundSvg;
    }
    const default_paint: svg.Paint = if (host.attr("fill")) |paint|
        try svg.optionalPaint(paint)
    else
        initial_fill;
    if (default_paint == .current_color) return error.UnsupportedBackgroundSvg;
    var picture: svg.Picture = .{ .view_box = vb };
    var fills: [8]ClassFill = undefined;
    const stylesheet = try hostedClassFills(&raw, &fills);
    var paths_seen: usize = 0;
    while (!std.mem.eql(u8, B.trim(raw), "</svg>")) {
        if (paths_seen == picture.paths.len) return error.UnsupportedBackgroundSvg;
        paths_seen += 1;
        const path = try readTag(&raw, "path");
        if (!path.self_closing) {
            raw = B.trim(raw);
            if (!std.mem.startsWith(u8, raw, "</path>")) return error.UnsupportedBackgroundSvg;
            raw = raw["</path>".len..];
        }
        for (path.attrs[0..path.len]) |attr| {
            if (!std.mem.eql(u8, attr.name, "d") and !std.mem.eql(u8, attr.name, "fill") and
                !std.mem.eql(u8, attr.name, "fill-rule") and !std.mem.eql(u8, attr.name, "class") and
                !std.mem.eql(u8, attr.name, "style"))
                return error.UnsupportedBackgroundSvg;
        }
        const data = path.attr("d") orelse return error.UnsupportedBackgroundSvg;
        if (natural_user_units) try inkInsideInitialViewport(data, width, height) else try svg.validatePath(data);
        var paint = if (path.attr("fill")) |v| try svg.optionalPaint(v) else default_paint;
        if (path.attr("class")) |classes| {
            var tokens = std.mem.tokenizeAny(u8, classes, " \n\t\r");
            while (tokens.next()) |class| if (!localClass(class)) return error.UnsupportedBackgroundSvg;
            for (stylesheet) |entry| {
                tokens.reset();
                while (tokens.next()) |class| {
                    if (std.mem.eql(u8, class, entry.name)) paint = entry.fill;
                }
            }
        }
        if (path.attr("style")) |authored| paint = (try hostedPathInlineFill(authored, default_paint)) orelse paint;
        const rule: svg.Rule = if (path.attr("fill-rule")) |v| rule: {
            if (std.mem.eql(u8, v, "nonzero")) break :rule .nonzero;
            if (std.mem.eql(u8, v, "evenodd")) break :rule .evenodd;
            return error.UnsupportedBackgroundSvg;
        } else .nonzero;
        if (paint == .none) continue;
        if (paint == .current_color) paint = .{ .rgb = initial_color orelse return error.UnsupportedBackgroundSvg };
        if (paint != .rgb) return error.UnsupportedBackgroundSvg;
        picture.paths[picture.count] = .{ .data = data, .rule = rule, .paint = paint.rgb };
        picture.count += 1;
    }
    if (picture.count == 0) return error.UnsupportedBackgroundSvg;
    return .{
        .picture = picture,
        .width = width,
        .height = height,
        .coordinates = if (natural_user_units) .initial_intrinsic_viewport else .authored_view_box,
        .dimensions_present = w != null,
    };
}

/// This boundary does not fetch or authenticate. The caller supplies an
/// available, type-checked, source/route/SHA-bound body from the host.
/// The existing background-position/no-repeat model, retaining exact
/// paint-space geometry for independently decoded indexed raster data.
/// A partial tile, repeat, different clipping box or nonfinite coordinate
/// remains unbound; do not sample against an invented destination.
pub fn positionIndexed(style: cascade.Style, slot: layout.OwnedGridCard.Rect, w: u16, h: u16, em: f64, rem: f64) !layout.OwnedGridCard.Rect {
    if (w == 0 or h == 0 or style.background_clip == .content_box or style.background_clip == .padding_box or
        !cascade.PaintRadius.squareAll(style.paintRadii()) or
        (style.background_attachment orelse .scroll) != .scroll or style.box_shadow != null)
        return error.UnsupportedIndexedPngPaint;
    const repeat = if (style.background_repeat) |p| p.raw else return error.UnsupportedIndexedPngPaint;
    if (!std.ascii.eqlIgnoreCase(B.trim(repeat), "no-repeat")) return error.UnsupportedIndexedPngPaint;
    const aw = @as(f64, @floatFromInt(slot.width)) / 64;
    const ah = @as(f64, @floatFromInt(slot.height)) / 64;
    const intrinsic_w: f64 = @floatFromInt(w);
    const intrinsic_h: f64 = @floatFromInt(h);
    const sizing = if (style.background_size) |p| p.raw else "auto";
    var terms = std.mem.tokenizeAny(u8, try B.first(sizing), B.ws);
    const sw = terms.next() orelse return error.UnsupportedIndexedPngPaint;
    const sh = terms.next() orelse "auto";
    if (terms.next() != null) return error.UnsupportedIndexedPngPaint;
    const asked_w = if (std.ascii.eqlIgnoreCase(sw, "auto")) null else try offset(sw, aw, em, rem);
    const asked_h = if (std.ascii.eqlIgnoreCase(sh, "auto")) null else try offset(sh, ah, em, rem);
    const dw = asked_w orelse if (asked_h) |v| v * intrinsic_w / intrinsic_h else intrinsic_w;
    const dh = asked_h orelse if (asked_w) |v| v * intrinsic_h / intrinsic_w else intrinsic_h;
    if (dw <= 0 or dh <= 0 or dw > aw or dh > ah) return error.UnsupportedIndexedPngPaint;
    const pos = if (style.background_position) |p| p.raw else "0% 0%";
    const axes = try B.positionAxes(try B.first(pos));
    const x = try axis(axes[0].slice(), aw - dw, true, em, rem);
    const y = try axis(axes[1].slice(), ah - dh, false, em, rem);
    if (x < 0 or y < 0 or x + dw > aw or y + dh > ah) return error.UnsupportedIndexedPngPaint;
    const width: u32 = @intFromFloat(@floor(dw * 64));
    const height: u32 = @intFromFloat(@floor(dh * 64));
    if (width == 0 or height == 0) return error.UnsupportedIndexedPngPaint;
    // The pinned DPR1 CSS raster background snaps its position and
    // requested destination size independently. Snapping opposite
    // edges would stretch some fractional placements by an extra pixel.
    const snapped_x = snapRaster(slot.x + @as(u32, @intFromFloat(@floor(x * 64))));
    const snapped_y = snapRaster(slot.y + @as(u32, @intFromFloat(@floor(y * 64))));
    const snapped_w = snapRaster(width);
    const snapped_h = snapRaster(height);
    if (snapped_w == 0 or snapped_h == 0 or snapped_x < snapRaster(slot.x) or snapped_y < snapRaster(slot.y) or
        @as(u64, snapped_x) + snapped_w > snapRaster(slot.x + slot.width) or
        @as(u64, snapped_y) + snapped_h > snapRaster(slot.y + slot.height))
        return error.UnsupportedIndexedPngPaint;
    return .{ .x = snapped_x, .y = snapped_y, .width = snapped_w, .height = snapped_h };
}

pub const PositionedRgb8Placement = struct {
    tile_x: i32,
    tile_y: i32,
    width: u16,
    height: u16,
    dimensions: B.IndexedPng.Dimensions,
    draw: layout.Rect,

    pub const Sampling = enum { identity, half_bilinear };

    // Both axes must have the same admitted sampling basis; one-axis
    // reductions and fractional/0-tap edges require independent proof.
    pub fn sampling(self: PositionedRgb8Placement) ?Sampling {
        if (self.width == 0 or self.height == 0) return null;
        const dw: u32 = self.width;
        const dh: u32 = self.height;
        const sw: u32 = self.dimensions.width;
        const sh: u32 = self.dimensions.height;
        if (sw == dw and sh == dh) return .identity;
        if (sw == dw * 2 and sh == dh * 2) return .half_bilinear;
        return null;
    }

    /// Keep true tile origin/size separate from the owner intersection.
    /// A negative tile origin never rebases either sampling phase.
    pub fn visible(self: PositionedRgb8Placement, owner: layout.Rect) ?layout.Rect {
        const left = @max(@as(i64, owner.x), self.tile_x);
        const top = @max(@as(i64, owner.y), self.tile_y);
        const right = @min(@as(i64, owner.x) + owner.width, @as(i64, self.tile_x) + self.width);
        const bottom = @min(@as(i64, owner.y) + owner.height, @as(i64, self.tile_y) + self.height);
        if (right <= left or bottom <= top) return null;
        return .{ .x = @intCast(left), .y = @intCast(top), .width = @intCast(right - left), .height = @intCast(bottom - top) };
    }
};

/// A CSS single-layer, no-repeat image in an integral owner. Different
/// background boxes, repeat, author transforms, composition/rounded clips
/// and device-snap rules are the caller's separate admission concerns.
pub fn positionOpaqueRgb8(style: cascade.Style, owner: layout.Rect, size: B.IndexedPng.Dimensions, em: f64, rem: f64) !?PositionedRgb8Placement {
    const sizing = if (style.background_size) |p| B.trim(p.raw) else "auto";
    const pos = if (style.background_position) |p| B.trim(p.raw) else "0% 0%";
    if (std.mem.indexOfScalar(u8, sizing, ',') != null or std.mem.indexOfScalar(u8, pos, ',') != null or
        owner.x > 32768 or owner.y > 32768 or owner.width == 0 or owner.height == 0 or
        size.width == 0 or size.height == 0)
        return error.UnprovedOwnedRgb8Background;
    const ow: f64 = @floatFromInt(owner.width);
    const oh: f64 = @floatFromInt(owner.height);
    const iw: f64 = @floatFromInt(size.width);
    const ih: f64 = @floatFromInt(size.height);
    var dw: f64 = undefined;
    var dh: f64 = undefined;
    if (std.ascii.eqlIgnoreCase(sizing, "cover") or std.ascii.eqlIgnoreCase(sizing, "contain")) {
        const fit = if (std.ascii.eqlIgnoreCase(sizing, "cover")) @max(ow / iw, oh / ih) else @min(ow / iw, oh / ih);
        dw = iw * fit;
        dh = ih * fit;
    } else {
        var terms = std.mem.tokenizeAny(u8, sizing, B.ws);
        const w = terms.next() orelse return error.UnprovedOwnedRgb8Background;
        const h = terms.next() orelse "auto";
        if (terms.next() != null) return error.UnprovedOwnedRgb8Background;
        const requested_w = if (std.ascii.eqlIgnoreCase(w, "auto")) null else try offset(w, ow, em, rem);
        const requested_h = if (std.ascii.eqlIgnoreCase(h, "auto")) null else try offset(h, oh, em, rem);
        dw = requested_w orelse if (requested_h) |extent| extent * iw / ih else iw;
        dh = requested_h orelse if (requested_w) |extent| extent * ih / iw else ih;
    }
    if (!std.math.isFinite(dw) or !std.math.isFinite(dh) or dw <= 0 or dh <= 0 or dw > 256 or dh > 256 or
        dw != @trunc(dw) or dh != @trunc(dh))
        return error.UnprovedOwnedRgb8Background;
    const axes = try B.positionAxes(pos);
    const dx = try axis(axes[0].slice(), ow - dw, true, em, rem);
    const dy = try axis(axes[1].slice(), oh - dh, false, em, rem);
    if (!std.math.isFinite(dx) or !std.math.isFinite(dy) or dx != @trunc(dx) or dy != @trunc(dy) or
        @abs(dx) > 32768 or @abs(dy) > 32768) return error.UnprovedOwnedRgb8Background;
    var out: PositionedRgb8Placement = .{
        .tile_x = @as(i32, @intCast(owner.x)) + @as(i32, @intFromFloat(dx)),
        .tile_y = @as(i32, @intCast(owner.y)) + @as(i32, @intFromFloat(dy)),
        .width = @intFromFloat(dw),
        .height = @intFromFloat(dh),
        .dimensions = size,
        .draw = undefined,
    };
    if (out.sampling() == null) return error.UnprovedOwnedRgb8Background;
    out.draw = out.visible(owner) orelse return null;
    return out;
}

fn snapRaster(px64: u32) u32 {
    // Use wide addition so even invalid model limits do not trap.
    return @intCast(((@as(u64, px64) + 32) / 64) * 64);
}

pub fn realizeHosted(style: cascade.Style, box: layout.Box, border: layout.Insets, em: f64, rem: f64, bytes: []const u8, expected: ?ExpectedDimensions) !Result {
    return realizeIntrinsic(style, box, border, em, rem, try readHostedSvg(bytes, expected), null);
}

/// A separate SVG image document does not inherit the embedding control's
/// CSS color. Authenticated path-only SVGs cannot declare color; a caller
/// that proved the stock light color scheme may resolve currentColor to
/// that independent image document's initial CanvasText.
pub fn realizeLightHostedControl(style: cascade.Style, box: layout.Box, border: layout.Insets, em: f64, rem: f64, bytes: []const u8) !Result {
    if (!box.actionable or box.line_count != 0 or (style.background_attachment orelse .scroll) != .scroll)
        return error.UnsupportedBackgroundSvg;
    const initial = cascade.systemRgb(.canvas_text, .light);
    return realizeIntrinsic(style, box, border, em, rem, try readHostedSvgWithInitialColor(bytes, null, initial), null);
}

fn offset(raw: []const u8, extent: f64, em: f64, rem: f64) Error!f64 {
    if (std.mem.endsWith(u8, raw, "%")) {
        const scalar = std.fmt.parseFloat(f64, raw[0 .. raw.len - 1]) catch return error.UnsupportedBackgroundSvg;
        if (!std.math.isFinite(scalar) or @abs(scalar) > 32768) return error.UnsupportedBackgroundSvg;
        return scalar * extent / 100;
    }
    inline for (.{ .{ "px", @as(f64, 1) }, .{ "em", em }, .{ "rem", rem } }) |parts| {
        const unit, const scale = parts;
        if (std.ascii.endsWithIgnoreCase(raw, unit) and raw.len > unit.len) {
            const n = std.fmt.parseFloat(f64, raw[0 .. raw.len - unit.len]) catch return error.UnsupportedBackgroundSvg;
            if (!std.math.isFinite(n) or @abs(n) > 32768) return error.UnsupportedBackgroundSvg;
            return n * scale;
        }
    }
    return if (std.mem.eql(u8, raw, "0")) 0 else error.UnsupportedBackgroundSvg;
}

fn axis(raw: []const u8, free: f64, horizontal: bool, em: f64, rem: f64) Error!f64 {
    var terms = std.mem.tokenizeAny(u8, raw, B.ws);
    const a = terms.next() orelse return error.UnsupportedBackgroundSvg;
    const b = terms.next();
    if (terms.next() != null) return error.UnsupportedBackgroundSvg;
    if (std.mem.eql(u8, a, "center") and b == null) return free / 2;
    const near = if (horizontal) "left" else "top";
    const far = if (horizontal) "right" else "bottom";
    if (std.mem.eql(u8, a, near)) return if (b) |x| try offset(x, free, em, rem) else 0;
    if (std.mem.eql(u8, a, far)) return free - (if (b) |x| try offset(x, free, em, rem) else 0);
    if (b != null) return error.UnsupportedBackgroundSvg;
    return offset(a, free, em, rem);
}
fn requireInt(px: f64) Error!u32 {
    if (!std.math.isFinite(px) or px < 0 or px > 4096 or @abs(px - @round(px)) > 1e-9)
        return error.UnsupportedBackgroundSvg;
    return @intFromFloat(@round(px));
}

fn diagonalPosition(raw: []const u8, free: f64, is_horizontal: bool, em: f64, rem: f64) !f64 {
    if (std.ascii.startsWithIgnoreCase(raw, "calc(")) {
        const length = try cascade.positionCalcBasis(raw, em, rem);
        return length.px + length.percent * free / 100;
    }
    return axis(raw, free, is_horizontal, em, rem);
}

const Tile = struct {
    left: u32,
    top: u32,
    side: u32,
    stop: B.HardStop,
};

fn makeTile(size: []const u8, position: []const u8, stop: B.HardStop, w: f64, h: f64, em: f64, rem: f64) !Tile {
    var sizes = std.mem.tokenizeAny(u8, size, B.ws);
    const side = try requireInt(try offset(sizes.next() orelse return error.UnsupportedBackgroundSvg, w, em, rem));
    const tall = try requireInt(try offset(sizes.next() orelse return error.UnsupportedBackgroundSvg, h, em, rem));
    // Pixel-center tie behavior is pinned only for these two even squares.
    if ((side != 4 and side != 6) or side != tall or sizes.next() != null) return error.UnsupportedBackgroundSvg;
    const axes = try B.positionAxes(position);
    const x = try diagonalPosition(axes[0].slice(), w - @as(f64, @floatFromInt(side)), true, em, rem);
    const y = try diagonalPosition(axes[1].slice(), h - @as(f64, @floatFromInt(side)), false, em, rem);
    const len: f64 = @floatFromInt(side);
    if (x < 0 or y < 0 or x + len > w or y + len > h) return error.UnsupportedBackgroundSvg;
    return .{ .left = try requireInt(x), .top = try requireInt(y), .side = side, .stop = stop };
}

fn placeDiagonal(style: cascade.Style, stops: [2]B.HardStop, box: layout.Box, border: layout.Insets, em: f64, rem: f64, color: ?cascade.Color, scratch: []u8) !?Result {
    const ink = color orelse return error.UnsupportedBackgroundSvg;
    if (ink.a != 255 or box.horizontal != null or box.continuations != null or
        style.box_shadow != null or (style.background_clip != null and style.background_clip != .border_box))
        return error.UnsupportedBackgroundSvg;
    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    if (v.y_64 % 64 != 0 or v.height_64 % 64 != 0) return error.UnsupportedBackgroundSvg;
    const area_w: f64 = @floatFromInt(box.rect.width -| (border.left + border.right));
    const area_h: f64 = @floatFromInt(v.height_64 / 64 -| (border.top + border.bottom));
    const repeat = try B.pair(if (style.background_repeat) |r| r.raw else "repeat");
    for (repeat) |r| if (!std.ascii.eqlIgnoreCase(r, "no-repeat")) return error.UnsupportedBackgroundSvg;
    const sizes = try B.pair(if (style.background_size) |size| size.raw else "auto");
    const positions = try B.pair(if (style.background_position) |position| position.raw else "0% 0%");
    var tiles: [2]Tile = undefined;
    for (&tiles, sizes, positions, stops) |*tile, size, pos, stop| tile.* = try makeTile(size, pos, stop, area_w, area_h, em, rem);
    const left = @min(tiles[0].left, tiles[1].left);
    const top = @min(tiles[0].top, tiles[1].top);
    const right = @max(tiles[0].left + tiles[0].side, tiles[1].left + tiles[1].side);
    const bottom = @max(tiles[0].top + tiles[0].side, tiles[1].top + tiles[1].side);
    if (style.hasCornerPaint()) {
        const bw: f64 = @floatFromInt(box.rect.width);
        const bh: f64 = @floatFromInt(v.height_64 / 64);
        const corners = try cascade.PaintRadius.resolve(style.paintRadii(), bw, bh);
        const x0: f64 = @floatFromInt(left + border.left);
        const y0: f64 = @floatFromInt(top + border.top);
        const x1: f64 = @floatFromInt(right + border.left);
        const y1: f64 = @floatFromInt(bottom + border.top);
        const clear_x = x0 >= @max(corners[0].x, corners[3].x) and x1 <= bw - @max(corners[1].x, corners[2].x);
        const clear_y = y0 >= @max(corners[0].y, corners[1].y) and y1 <= bh - @max(corners[2].y, corners[3].y);
        if (!clear_x and !clear_y) return error.UnsupportedBackgroundSvg;
    }
    var used: usize = 0;
    // Write one combined path of covered device-pixel intervals. A
    // diagonal SVG triangle would anti-alias the hard stop. In the stock
    // integer 1x path, Skia chooses the later stop at coincident ties.
    for (tiles) |tile| {
        for (0..tile.side) |row| {
            const j: u32 = @intCast(row);
            const x = tile.left - left;
            const y = tile.top - top + j;
            const from = switch (tile.stop) {
                .color_toward_top_right => x + j,
                .color_toward_top_left => x,
            };
            const until = switch (tile.stop) {
                .color_toward_top_right => x + tile.side,
                .color_toward_top_left => x + tile.side - j - 1,
            };
            if (until == from) continue;
            const record = std.fmt.bufPrint(scratch[used..], "M{d} {d}H{d}V{d}H{d}Z", .{ from, y, until, y + 1, from }) catch
                return error.UnsupportedBackgroundSvg;
            used += record.len;
        }
    }
    try svg.validatePath(scratch[0..used]);
    var picture: svg.Picture = .{
        .view_box = .{ .x = 0, .y = 0, .width = @floatFromInt(right - left), .height = @floatFromInt(bottom - top) },
        .count = 1,
    };
    picture.paths[0] = .{ .data = scratch[0..used], .rule = .nonzero, .paint = ink };
    return .{ .picture = picture, .rect = .{
        .x = box.rect.x + border.left + left,
        .y = v.y_64 / 64 + border.top + top,
        .width = right - left,
        .height = bottom - top,
    }, .bottom = null };
}

pub const RepeatDiagonal = struct {
    clip: layout.Rect,
    origin_x: i64,
    origin_y: i64,
    tint: cascade.Color,
};

pub fn realizeRepeatDiagonal(style: cascade.Style, box: layout.Box, border: layout.Insets, em: f64, rem: f64, color: ?cascade.Color, ink: B.DiagonalInk, viewport: layout.Options) !RepeatDiagonal {
    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    // Grid layout publishes exact inline edge metadata even when both
    // edges coincide with the existing integral border box. This repeat
    // renderer can use that box only when no subpixel edge is discarded.
    if (box.horizontal) |h| {
        const unit = layout.subpixels_per_px;
        if (h.x_px64 % unit != 0 or h.width_px64 % unit != 0 or
            h.x_px64 / unit != box.rect.x or h.width_px64 / unit != box.rect.width)
            return error.UnsupportedBackgroundSvg;
    }
    if (v.y_64 % 64 != 0 or v.height_64 % 64 != 0 or box.continuations != null or
        !cascade.PaintRadius.squareAll(style.paintRadii()) or
        (style.background_clip orelse .border_box) != .border_box or (style.box_shadow != null and style.box_shadow.? != .none))
        return error.UnsupportedBackgroundSvg;
    const repeat = if (style.background_repeat) |entry| B.trim(entry.raw) else "repeat";
    if (!std.ascii.eqlIgnoreCase(repeat, "repeat") and !std.ascii.eqlIgnoreCase(repeat, "repeat repeat"))
        return error.UnsupportedBackgroundSvg;
    const size = style.background_size orelse return error.UnsupportedBackgroundSvg;
    var lengths = std.mem.tokenizeAny(u8, size.raw, B.ws);
    const x = lengths.next() orelse return error.UnsupportedBackgroundSvg;
    const y = lengths.next() orelse return error.UnsupportedBackgroundSvg;
    if (lengths.next() != null or !std.ascii.eqlIgnoreCase(x, "10px") or !std.ascii.eqlIgnoreCase(y, "10px"))
        return error.UnsupportedBackgroundSvg;
    const fixed = switch (style.background_attachment orelse .scroll) {
        .scroll => false,
        .fixed => true,
        .local => return error.UnsupportedBackgroundSvg,
    };
    const width = if (fixed) viewport.width else box.rect.width -| (border.left + border.right);
    const height = if (fixed) viewport.height else v.height_64 / 64 -| (border.top + border.bottom);
    if (width == 0 or height == 0) return error.UnsupportedBackgroundSvg;
    const position = if (style.background_position) |entry| entry.raw else "0% 0%";
    const sides = try B.positionAxes(position);
    const dx = try axis(sides[0].slice(), @as(f64, @floatFromInt(width)) - 10, true, em, rem);
    const dy = try axis(sides[1].slice(), @as(f64, @floatFromInt(height)) - 10, false, em, rem);
    if (!std.math.isFinite(dx) or !std.math.isFinite(dy) or dx != @trunc(dx) or dy != @trunc(dy) or
        @abs(dx) > layout.max_viewport_axis or @abs(dy) > layout.max_document_height) return error.UnsupportedBackgroundSvg;
    return .{
        .clip = .{ .x = box.rect.x, .y = v.y_64 / 64, .width = box.rect.width, .height = v.height_64 / 64 },
        .origin_x = @as(i64, @intFromFloat(dx)) + (if (fixed) @as(i64, 0) else @as(i64, box.rect.x) + border.left),
        .origin_y = @as(i64, @intFromFloat(dy)) + (if (fixed) @as(i64, viewport.scroll_y) else @as(i64, v.y_64 / 64) + border.top),
        .tint = switch (ink) {
            .current => color orelse return error.UnsupportedBackgroundSvg,
            .rgba => |rgba| .{ .r = rgba[0], .g = rgba[1], .b = rgba[2], .a = rgba[3] },
        },
    };
}

pub fn realize(style: cascade.Style, box: layout.Box, border: layout.Insets, em: f64, rem: f64, color: ?cascade.Color, scratch: []u8) !?Result {
    const image = style.background_image orelse return null;
    if (image.hard_stops) |stops| return placeDiagonal(style, stops, box, border, em, rem, color, scratch);
    const source = (try B.source(image.raw)) orelse return null;
    const art = try readSvg(source.svg_data, scratch);
    return try realizeIntrinsic(style, box, border, em, rem, art, source.bottom);
}

/// Owned CSS background artwork whose actual native inline position and
/// used sizes are integral, but whose document block origin is fractional.
/// Preserve that origin in the existing native SVG compositor coordinate
/// stream. This does not change the default hosted-image admission.
pub fn realizeHostedVertical64(style: cascade.Style, box: layout.Box, em: f64, rem: f64, bytes: []const u8) !Result {
    const verified = try readOwnedHostedSvg(bytes);
    return realizeIntrinsicScoped(style, box, .{}, em, rem, verified, null, true);
}

/// A source-owned constant gradient, realized in the existing ordered
/// background graphic slot. It is not an independent hit-test or SVG node.
pub noinline fn uniformOrdinaryTile(style: *const cascade.Style, box: *const layout.Box, ink: [4]u8, scratch: []u8) !?Result {
    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    if (ink[3] != 255 or box.continuations != null or box.actionable or
        box.visible == null or !std.meta.eql(box.visible.?, box.rect) or
        v.y_64 != @as(u64, box.rect.y) * 64 or v.height_64 != @as(u64, box.rect.height) * 64 or
        (style.background_clip orelse .border_box) != .border_box or style.background_position != null or
        (style.background_attachment orelse .scroll) != .scroll or style.hasCornerPaint() or
        (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible)
        return error.UnsupportedBackgroundSvg;
    if (box.horizontal) |h| {
        if (h.x_px64 != @as(u64, box.rect.x) * 64 or h.width_px64 != @as(u64, box.rect.width) * 64)
            return error.UnsupportedBackgroundSvg;
    }
    const repeat = style.background_repeat orelse return error.UnsupportedBackgroundSvg;
    if (!std.ascii.eqlIgnoreCase(B.trim(repeat.raw), "no-repeat")) return error.UnsupportedBackgroundSvg;
    const authored = style.background_size orelse return error.UnsupportedBackgroundSvg;
    const size = if (authored.horizontal == .uniform_tile_size)
        authored.horizontal.uniform_tile_size
    else
        B.UniformTile.size(authored.raw, 16, 16, .legacy) catch return error.UnsupportedBackgroundSvg;
    const clipped = B.UniformTile.clip(size, .{ .width = box.rect.width, .height = box.rect.height });
    if (clipped.width == 0 or clipped.height == 0) return null;
    const path = try std.fmt.bufPrint(scratch, "M0 0H{d}V{d}H0Z", .{ clipped.width, clipped.height });
    try svg.validatePath(path);
    var picture: svg.Picture = .{
        .view_box = .{ .x = 0, .y = 0, .width = @floatFromInt(clipped.width), .height = @floatFromInt(clipped.height) },
        .count = 1,
    };
    picture.paths[0] = .{ .data = path, .rule = .nonzero, .paint = .{ .r = ink[0], .g = ink[1], .b = ink[2], .a = ink[3] } };
    return .{ .picture = picture, .rect = .{ .x = box.rect.x, .y = box.rect.y, .width = clipped.width, .height = clipped.height }, .bottom = null };
}

fn realizeIntrinsic(style: cascade.Style, box: layout.Box, border: layout.Insets, em: f64, rem: f64, art: Intrinsic, bottom: ?[4]u8) !Result {
    return realizeIntrinsicScoped(style, box, border, em, rem, art, bottom, false);
}

fn realizeIntrinsicScoped(style: cascade.Style, box: layout.Box, border: layout.Insets, em: f64, rem: f64, art: Intrinsic, bottom: ?[4]u8, owned_vertical: bool) !Result {
    const repeat = if (style.background_repeat) |r| r.raw else "repeat";
    if (!std.ascii.eqlIgnoreCase(try B.first(repeat), "no-repeat")) return error.UnsupportedBackgroundSvg;
    if (bottom != null) {
        const last = (try B.last(repeat, 2)) orelse return error.UnsupportedBackgroundSvg;
        if (!std.ascii.eqlIgnoreCase(last, "repeat")) return error.UnsupportedBackgroundSvg;
    }
    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    if ((!owned_vertical and v.y_64 % 64 != 0) or v.height_64 % 64 != 0 or box.horizontal != null or
        box.continuations != null or style.background_clip == .content_box or style.background_clip == .padding_box or
        (style.box_shadow != null and style.box_shadow.? != .none))
        return error.UnsupportedBackgroundSvg;
    const area_width: f64 = @floatFromInt(box.rect.width -| (border.left + border.right));
    const area_height: f64 = @floatFromInt(v.height_64 / 64 -| (border.top + border.bottom));
    const sizing = if (style.background_size) |size| size.raw else "auto";
    var lens = std.mem.tokenizeAny(u8, try B.first(sizing), B.ws);
    const w = lens.next() orelse return error.UnsupportedBackgroundSvg;
    const h = lens.next() orelse "auto";
    if (lens.next() != null) return error.UnsupportedBackgroundSvg;
    const width = if (std.ascii.eqlIgnoreCase(w, "auto")) null else try offset(w, area_width, em, rem);
    const height = if (std.ascii.eqlIgnoreCase(h, "auto")) null else try offset(h, area_height, em, rem);
    // A viewBox without intrinsic dimensions gives only an aspect ratio,
    // never a natural size. An authored CSS dimension supplies the basis.
    if (!art.dimensions_present and width == null and height == null) return error.UnsupportedBackgroundSvg;
    const used_w = width orelse if (height) |a| a * art.width / art.height else art.width;
    const used_h = height orelse if (width) |a| a * art.height / art.width else art.height;
    if (area_width <= 0 or area_height <= 0 or used_w <= 0 or used_h <= 0) return error.UnsupportedBackgroundSvg;
    if (art.coordinates == .initial_intrinsic_viewport and
        (used_w != art.width or used_h != art.height or bottom != null))
        return error.UnsupportedBackgroundSvg;
    if (bottom != null) if (try B.last(sizing, 2)) |second| {
        // With repeat/repeat an opaque solid-gradient image fills the
        // border-area clip. Accept only positive second image sizes.
        var second_terms = std.mem.tokenizeAny(u8, second, B.ws);
        while (second_terms.next()) |s| if (!std.ascii.eqlIgnoreCase(s, "auto") and try offset(s, area_width, em, rem) <= 0) return error.UnsupportedBackgroundSvg;
    };
    const pos = if (style.background_position) |p| p.raw else "0% 0%";
    const axes = try B.positionAxes(try B.first(pos));
    const x = try axis(axes[0].slice(), area_width - used_w, true, em, rem);
    const y = try axis(axes[1].slice(), area_height - used_h, false, em, rem);
    // No partial image/corner clipping or subpixel placement in this lane.
    if (x < 0 or y < 0 or x + used_w > area_width or y + used_h > area_height) return error.UnsupportedBackgroundSvg;
    if (!cascade.PaintRadius.squareAll(style.paintRadii())) {
        // A drawing entirely within either central strip cannot intersect a
        // rounded corner. Distinct corner radii are resolved against border
        // box size, while positioning remains anchored to the padding box.
        const bw: f64 = @floatFromInt(box.rect.width);
        const bh: f64 = @floatFromInt(v.height_64 / 64);
        const c = try cascade.PaintRadius.resolve(style.paintRadii(), bw, bh);
        const image_x = x + @as(f64, @floatFromInt(border.left));
        const image_y = y + @as(f64, @floatFromInt(border.top));
        const interior_x = image_x >= @max(c[0].x, c[3].x) and image_x + used_w <= bw - @max(c[1].x, c[2].x);
        const interior_y = image_y >= @max(c[0].y, c[1].y) and image_y + used_h <= bh - @max(c[2].y, c[3].y);
        if (!interior_x and !interior_y) return error.UnsupportedBackgroundSvg;
    }
    const b = if (bottom) |c| cascade.Color{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] } else null;
    return .{ .picture = art.picture, .rect = .{
        .x = box.rect.x + border.left + try requireInt(x),
        .y = v.y_64 / 64 + border.top + try requireInt(y),
        .width = try requireInt(used_w),
        .height = try requireInt(used_h),
    }, .bottom = b, .vertical = if (owned_vertical) .{
        .y_64 = v.y_64 + (border.top + try requireInt(y)) * 64,
        .height_64 = (try requireInt(used_h)) * 64,
    } else null };
}

test "closed data images reject foreign attributes and markup" {
    var scratch: [1024]u8 = undefined;
    const data = "%3Csvg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16'%3E%3Cpath fill='%2300ff00' d='M0 0H16V16H0Z'/%3E%3C/svg%3E";
    const original = try readSvg(data, &scratch);
    try std.testing.expectEqual(@as(f64, 16), original.width);
    try std.testing.expectEqual(@as(u8, 255), original.picture.paths[0].paint.g);
    try std.testing.expectError(error.UnsupportedBackgroundSvg, readSvg("%3Csvg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16'%3E%3Cscript/%3E%3C/svg%3E", &scratch));
}

test "fixed repeat stripe accepts exact integral grid edges but not fractional projections" {
    const style: cascade.Style = .{
        .background_size = .{ .raw = "10px 10px" },
        .background_position = .{ .raw = "0% 0%" },
        .background_attachment = .fixed,
    };
    const border: layout.Insets = .{ .left = 1, .right = 1 };
    const ink: B.DiagonalInk = .{ .rgba = .{ 3, 7, 18, 13 } };
    const opt: layout.Options = .{ .width = 1280, .height = 800, .scroll_y = 137 };
    const bounds: layout.Rect = .{ .x = 288, .y = 57, .width = 40, .height = 2490 };
    var strip: layout.Box = .{
        .id = 1,
        .rect = bounds,
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
        .precise = layout.VerticalGeometry.fromRect(bounds),
    };
    const old = try realizeRepeatDiagonal(style, strip, border, 16, 16, null, ink, opt);
    strip.horizontal = .{ .x_px64 = 288 * 64, .width_px64 = 40 * 64, .content_px64 = 38 * 64 };
    const exact = try realizeRepeatDiagonal(style, strip, border, 16, 16, null, ink, opt);
    try std.testing.expectEqualDeep(old, exact);
    try std.testing.expectEqualDeep(bounds, exact.clip);
    try std.testing.expectEqual(@as(i64, 0), exact.origin_x);
    try std.testing.expectEqual(@as(i64, 137), exact.origin_y);
    strip.horizontal.?.x_px64 += 1;
    try std.testing.expectError(error.UnsupportedBackgroundSvg, realizeRepeatDiagonal(style, strip, border, 16, 16, null, ink, opt));
    strip.horizontal.?.x_px64 -= 1;
    strip.horizontal.?.width_px64 += 1;
    try std.testing.expectError(error.UnsupportedBackgroundSvg, realizeRepeatDiagonal(style, strip, border, 16, 16, null, ink, opt));
}

test "owned natural SVG extent has identity user units and true center offsets" {
    const source = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24px\"><path d=\"M1 1H16V16H1Z\" fill=\"#131314\"/></svg>";
    const art = try readOwnedHostedSvg(source);
    try std.testing.expectEqual(.initial_intrinsic_viewport, art.coordinates);
    try std.testing.expectEqual(@as(f64, 24), art.width);
    try std.testing.expectEqual(@as(f64, 24), art.height);
    try std.testing.expectEqual(@as(usize, 1), art.picture.items().len);
    try std.testing.expectError(error.UnsupportedBackgroundSvg, readHostedSvg(source, null));

    const box: layout.Box = .{
        .id = 3,
        .rect = .{ .x = 27, .y = 70, .width = 32, .height = 33 },
        .precise = .{ .y_64 = 70 * 64 + 37, .height_64 = 32 * 64 },
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
    };
    var paint: cascade.Style = .{
        .background_size = .{ .raw = "24px 24px" },
        .background_position = .{ .raw = "50%" },
        .background_repeat = .{ .raw = "no-repeat" },
    };
    const actual = try realizeHostedVertical64(paint, box, 16, 16, source);
    try std.testing.expectEqual(@as(u32, 31), actual.rect.x);
    try std.testing.expectEqual(@as(u32, 74 * 64 + 37), actual.vertical.?.y_64);
    try std.testing.expectEqual(@as(u32, 24 * 64), actual.vertical.?.height_64);
    try std.testing.expectEqual(@as(u32, 24), actual.rect.width);
    paint.background_size = .{ .raw = "22px 22px" };
    try std.testing.expectError(error.UnsupportedBackgroundSvg, realizeHostedVertical64(paint, box, 16, 16, source));
    paint.background_size = .{ .raw = "24px 24px" };
    paint.background_position = .{ .raw = "33% 50%" };
    try std.testing.expectError(error.UnsupportedBackgroundSvg, realizeHostedVertical64(paint, box, 16, 16, source));
}

test "unresolved sizes, path overflow and effects cannot get a natural SVG extent" {
    for ([_][]const u8{
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\"><path d=\"M1 1H8V8H1Z\"/></svg>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24%\" height=\"24\"><path d=\"M1 1H8V8H1Z\"/></svg>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"23.5px\"><path d=\"M1 1H8V8H1Z\"/></svg>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><path d=\"M-4 1H8V8H1Z\"/></svg>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><path transform=\"translate(4)\" d=\"M1 1H8V8H1Z\"/></svg>",
    }) |rejected| try std.testing.expectError(error.UnsupportedBackgroundSvg, readOwnedHostedSvg(rejected));
}

test "hosted path fill declarations follow presentation, class, and inherited precedence" {
    const open = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 40 48\" fill=\"#123456\">" ++
        "<style>.class-paint{fill:#445566;}</style>";
    const tail = "</svg>";
    const data = " d=\"M0 0h40v48H0z\" class=\"class-paint\" fill=\"#def\"";
    const with_both = try readHostedSvg(open ++ "<path" ++ data ++ " style=\"  FILL: #f00; fill: #00ff00 ;\"/>" ++ tail, null);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 255, .b = 0 }, with_both.picture.paths[0].paint);
    const inherited = try readHostedSvg(open ++ "<path" ++ data ++ " style=\"fill:inherit\"/><path" ++ data ++ " style=\"fill: UnSet;\"/>" ++ tail, null);
    try std.testing.expectEqual(@as(usize, 2), inherited.picture.count);
    for (inherited.picture.paths[0..inherited.picture.count]) |p| {
        try std.testing.expectEqual(cascade.Color{ .r = 18, .g = 52, .b = 86 }, p.paint);
    }
    const initial_and_none = try readHostedSvg(open ++ "<path" ++ data ++ " style=\"fill:none\"/><path" ++ data ++ " style=\"fill:initial\"/>" ++ tail, null);
    try std.testing.expectEqual(@as(usize, 1), initial_and_none.picture.count);
    try std.testing.expectEqual(cascade.Color{ .r = 0, .g = 0, .b = 0 }, initial_and_none.picture.paths[0].paint);
    const default = try readHostedSvg(open ++ "<path" ++ data ++ " style=\" ; \"/>" ++ tail, null);
    try std.testing.expectEqual(cascade.Color{ .r = 68, .g = 85, .b = 102 }, default.picture.paths[0].paint);
    inline for (.{
        "fill:#fff;stroke:#000",
        "fill:#fff;opacity:0",
        "fill:#fff;fill-opacity:0",
        "fill:var(--x)",
        "fill:url(#other)",
        "fill:#fff !important",
        "fill:revert",
        "fill:inherit;fill:#fff;fill:#fff;fill:#fff;fill:#fff",
    }) |unbound| {
        try std.testing.expectError(error.UnsupportedBackgroundSvg, readHostedSvg(open ++ "<path" ++ data ++ " style=\"" ++ unbound ++ "\"/>" ++ tail, null));
    }
}
