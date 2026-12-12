//! Detached static SVG paint token extractor. It owns no URL loader or HTML
//! serialization. Callers bind authored CSS and actual box geometry.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");

pub const max_paths = 12;
pub const max_path_bytes = 4096;
pub const max_path_segments = 512;
pub const OwnedColorPathGroup = struct { group: usize, path: usize };

pub const AttributeReader = struct {
    ptr: *const anyopaque,
    get: *const fn (*const anyopaque, usize) []const cascade.Attribute,
    proof: ?*const fn (*const anyopaque, usize, ?usize) bool = null,
    direct_path_fill: ?*const fn (*const anyopaque, usize) anyerror!?Paint = null,
    hint: ?*const fn (*const anyopaque, usize, ?usize, cascade.SvgShapeRendering, ?cascade.SvgShapeRendering) anyerror!cascade.SvgShapeRendering = null,
    host_parent_hint: cascade.SvgShapeRendering = .auto,
    owned_color_path_group: ?OwnedColorPathGroup = null,
    owned_translated_group: ?usize = null,
    fn stageHint(self: AttributeReader, i: usize, clone: ?usize, state: *ShapeStyle) !void {
        if (self.hint) |choose| {
            state.shape_hint = try choose(self.ptr, i, clone, state.shape_hint, state.presentation_hint);
            state.presentation_hint = null;
        }
    }
    fn acceptsStyle(self: AttributeReader, attr: cascade.Attribute, state: *ShapeStyle) !bool {
        if (self.hint != null and keyword(attr.name, "shape-rendering")) {
            if (state.presentation_hint != null) return error.UnsupportedSvgAttribute;
            const value = dom.trim(attr.value);
            state.presentation_hint = if (std.ascii.eqlIgnoreCase(value, "initial")) .auto else if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset")) state.shape_hint else cascade.SvgShapeRendering.parse(value) catch return error.UnsupportedSvgAttribute;
            return true;
        }
        return attributeStyle(attr, state);
    }
    fn paints(self: AttributeReader, i: usize, cloned_under_use: ?usize) bool {
        return if (self.proof) |proof| proof(self.ptr, i, cloned_under_use) else true;
    }
    fn attrs(self: AttributeReader, i: usize) []const cascade.Attribute {
        return self.get(self.ptr, i);
    }
};

pub const Band = struct {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
};

pub const Rule = enum { nonzero, evenodd };
pub const Paint = union(enum) {
    none,
    current_color,
    rgb: cascade.Color,
    vector_lab: cascade.SvgLab,

    fn resolve(paint: Paint, inherited_color: cascade.Color) cascade.Color {
        return switch (paint) {
            .none => .{ .r = 0, .g = 0, .b = 0, .a = 0 },
            .current_color => inherited_color,
            .rgb => |c| c,
            .vector_lab => .{ .r = 0, .g = 0, .b = 0, .a = 0 },
        };
    }
};

pub const Cap = enum { butt, round, square };
pub const Join = enum { miter, round, bevel };
pub const Stroke = struct {
    ink: cascade.Color,
    width: f64,
    cap: Cap,
    join: Join,
};

pub const Oval = struct {
    kind: enum { circle, ellipse },
    cx: f64,
    cy: f64,
    rx: f64,
    ry: f64,
    origin_rotation: ?f64 = null,
};
pub const Path = struct {
    shape_hint: cascade.SvgShapeRendering = .auto,
    oval: ?Oval = null,
    translation: Translation = .{},
    /// Numeric, grammar-checked path data only. XML markup is never carried.
    data: []const u8,
    rule: Rule,
    paint: cascade.Color,
    vector_lab: ?cascade.SvgLab = null,
    stroke: ?Stroke = null,
};

pub const Picture = struct {
    view_box: Band,
    paths: [max_paths]Path = undefined,
    count: usize = 0,

    fn push(self: *Picture, primitive: Path) !void {
        if (self.count == self.paths.len) return error.SvgPathLimit;
        self.paths[self.count] = primitive;
        self.count += 1;
    }

    pub fn items(self: *const Picture) []const Path {
        return self.paths[0..self.count];
    }

    /// Default preserveAspectRatio, xMidYMid meet. Origins are image-local.
    pub fn fit(self: Picture, width: f64, height: f64) !Band {
        if (!std.math.isFinite(width) or !std.math.isFinite(height) or width <= 0 or height <= 0 or width > 4096 or height > 4096)
            return error.UnsupportedSvgViewport;
        const scale = @min(width / self.view_box.width, height / self.view_box.height);
        return .{
            .x = (width - self.view_box.width * scale) / 2 - self.view_box.x * scale,
            .y = (height - self.view_box.height * scale) / 2 - self.view_box.y * scale,
            .width = scale,
            .height = scale,
        };
    }
};

fn keyword(raw: []const u8, expected: []const u8) bool {
    return std.mem.eql(u8, raw, expected);
}

pub fn optionalPaint(value: []const u8) !Paint {
    if (std.ascii.eqlIgnoreCase(value, "none")) return .none;
    if (std.ascii.eqlIgnoreCase(value, "currentcolor")) return .current_color;
    const rgba = cascade.ColorCSSOM.paintSolidBackground(value, .{}) orelse return error.UnsupportedSvgFill;
    return .{ .rgb = .{ .r = rgba[0], .g = rgba[1], .b = rgba[2], .a = rgba[3] } };
}

fn ruleOf(value: []const u8) !Rule {
    if (keyword(value, "evenodd")) return .evenodd;
    if (keyword(value, "nonzero")) return .nonzero;
    return error.UnsupportedSvgFillRule;
}

fn localName(raw: []const u8) bool {
    if (raw.len == 0 or raw.len > 64 or !(std.ascii.isAlphabetic(raw[0]) or raw[0] == '_')) return false;
    for (raw) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return false;
    return true;
}

fn space(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n';
}

fn onlySpace(raw: []const u8) bool {
    for (raw) |c| if (!space(c)) return false;
    return true;
}

fn numeric(raw: []const u8, at: *usize) !f64 {
    const start = at.*;
    if (at.* < raw.len and (raw[at.*] == '+' or raw[at.*] == '-')) at.* += 1;
    var count: usize = 0;
    while (at.* < raw.len and std.ascii.isDigit(raw[at.*])) : (at.* += 1) count += 1;
    if (at.* < raw.len and raw[at.*] == '.') {
        at.* += 1;
        while (at.* < raw.len and std.ascii.isDigit(raw[at.*])) : (at.* += 1) count += 1;
    }
    if (count == 0) return error.UnsupportedSvgNumber;
    if (at.* < raw.len and (raw[at.*] == 'e' or raw[at.*] == 'E')) {
        at.* += 1;
        if (at.* < raw.len and (raw[at.*] == '+' or raw[at.*] == '-')) at.* += 1;
        const exponent = at.*;
        while (at.* < raw.len and std.ascii.isDigit(raw[at.*])) : (at.* += 1) {}
        if (exponent == at.*) return error.UnsupportedSvgNumber;
    }
    if (at.* - start > 28) return error.UnsupportedSvgNumber;
    const value = std.fmt.parseFloat(f64, raw[start..at.*]) catch return error.UnsupportedSvgNumber;
    if (!std.math.isFinite(value) or @abs(value) > 32768) return error.UnsupportedSvgNumber;
    return value;
}

fn skipSpace(raw: []const u8, at: *usize) void {
    while (at.* < raw.len and space(raw[at.*])) at.* += 1;
}

fn skipSeparator(raw: []const u8, at: *usize) bool {
    skipSpace(raw, at);
    if (at.* < raw.len and raw[at.*] == ',') {
        at.* += 1;
        skipSpace(raw, at);
        return true;
    }
    return false;
}

pub fn viewBox(raw: []const u8) !Band {
    var at: usize = 0;
    var terms: [4]f64 = undefined;
    for (&terms, 0..) |*part, n| {
        if (n == 0) skipSpace(raw, &at) else {
            const before = at;
            _ = skipSeparator(raw, &at);
            if (before == at) return error.UnsupportedSvgViewBox;
        }
        part.* = try numeric(raw, &at);
    }
    skipSpace(raw, &at);
    if (at != raw.len or terms[2] < 1.0 / 1024.0 or terms[3] < 1.0 / 1024.0) return error.UnsupportedSvgViewBox;
    return .{ .x = terms[0], .y = terms[1], .width = terms[2], .height = terms[3] };
}

/// The LayoutUnit contribution of an SVG with no supplied width and
/// one definite CSS height. Keep sizing apart from fit/preserveAspectRatio:
/// the placed viewport may have a slightly different ratio after truncation.
pub fn integralViewBoxWidth64(raw: []const u8, definite_height_64: u32) !u32 {
    if (definite_height_64 == 0 or definite_height_64 > 4096 * 64)
        return error.UnsupportedSvgViewport;
    const band = try viewBox(raw);
    if (@trunc(band.width) != band.width or @trunc(band.height) != band.height)
        return error.UnsupportedSvgViewport;
    const w: u64 = @intFromFloat(band.width);
    const h: u64 = @intFromFloat(band.height);
    const result = @as(u64, definite_height_64) * w / h;
    if (result < 64 or result > 4096 * 64) return error.UnsupportedSvgViewport;
    return @intCast(result);
}

fn thousandths(raw: []const u8) !u64 {
    var n: u64 = 0;
    var digits: usize = 0;
    var frac: usize = 0;
    var dot = false;
    for (raw) |c| {
        if (c == '.' and !dot) {
            dot = true;
            continue;
        }
        if (!std.ascii.isDigit(c) or digits >= 7 or (dot and frac == 3))
            return error.UnsupportedSvgViewport;
        digits += 1;
        if (dot) frac += 1;
        n = n * 10 + (c - '0');
    }
    if (digits == 0 or n == 0 or (dot and frac == 0)) return error.UnsupportedSvgViewport;
    for (frac..3) |_| n *= 10;
    if (n > 4096 * 1000) return error.UnsupportedSvgViewport;
    return n;
}

/// A definite CSS inline size and an auto block dimension use the
/// authored intrinsic viewBox ratio. Do not round before placing the
/// true replaced flex item or before deriving the SVG's own fit.
pub fn boundedViewBoxHeight64(raw: []const u8, width_64: u32) !u32 {
    _ = try viewBox(raw);
    if (width_64 == 0 or width_64 > 4096 * 64) return error.UnsupportedSvgViewport;
    var terms = std.mem.tokenizeAny(u8, raw, " \t\r\n\x0c,");
    _ = terms.next() orelse return error.UnsupportedSvgViewport;
    _ = terms.next() orelse return error.UnsupportedSvgViewport;
    const w = try thousandths(terms.next() orelse return error.UnsupportedSvgViewport);
    const h = try thousandths(terms.next() orelse return error.UnsupportedSvgViewport);
    if (terms.next() != null) return error.UnsupportedSvgViewport;
    const used = @as(u64, width_64) * h / w;
    if (used < 64 or used > 4096 * 64) return error.UnsupportedSvgViewport;
    return @intCast(used);
}

test "authored decimal viewBox ratio stays exact through app-unit flooring" {
    try std.testing.expectEqual(@as(u32, 6451), try boundedViewBoxHeight64("-10.5 -9.45 21 18.9", 112 * 64));
    try std.testing.expectEqual(@as(u32, 5529), try boundedViewBoxHeight64("-10.5,-9.45,21,18.9", 96 * 64));
    try std.testing.expectEqual(@as(u32, 6144), try boundedViewBoxHeight64("0 0 21 16.8", 120 * 64));
    try std.testing.expectError(error.UnsupportedSvgViewport, boundedViewBoxHeight64("0 0 21 18.9001", 112 * 64));
}

fn arity(cmd: u8) ?usize {
    return switch (std.ascii.toUpper(cmd)) {
        'M', 'L', 'T' => 2,
        'H', 'V' => 1,
        'S', 'Q' => 4,
        'C' => 6,
        'A' => 7,
        'Z' => 0,
        else => null,
    };
}

pub const PathCommand = enum(u8) {
    move = 'M',
    move_relative = 'm',
    line = 'L',
    line_relative = 'l',
    horizontal = 'H',
    horizontal_relative = 'h',
    vertical = 'V',
    vertical_relative = 'v',
    cubic = 'C',
    cubic_relative = 'c',
    smooth_cubic = 'S',
    smooth_cubic_relative = 's',
    quadratic = 'Q',
    quadratic_relative = 'q',
    smooth_quadratic = 'T',
    smooth_quadratic_relative = 't',
    arc = 'A',
    arc_relative = 'a',
    close = 'Z',
    close_relative = 'z',
};

pub const PathSegment = struct {
    command: PathCommand,
    arguments: [7]f64,

    pub fn operands(self: *const PathSegment) []const f64 {
        return self.arguments[0..arity(@backingInt(self.command)).?];
    }
};

/// Single lexical parser for validation and typed path consumers. `scratch`
/// may be partially written on failure, but returned segments are visible only
/// after validating the complete bounded path. Path geometry stays relative
/// until the next stage (winding, closure and reflected controls are not
/// inferred from lexical validity).
pub fn decodePath(raw: []const u8, scratch: []PathSegment) ![]const PathSegment {
    return scratch[0..try parsePath(true, raw, scratch)];
}

pub fn validatePath(raw: []const u8) !void {
    _ = try parsePath(false, raw, &.{});
}

fn parsePath(comptime capture: bool, raw: []const u8, scratch: []PathSegment) !usize {
    if (raw.len == 0 or raw.len > max_path_bytes) return error.SvgPathLimit;
    var at: usize = 0;
    var current: ?u8 = null;
    var groups: usize = 0;
    while (true) {
        const comma = if (groups != 0 and current != null) skipSeparator(raw, &at) else result: {
            skipSpace(raw, &at);
            break :result false;
        };
        if (at == raw.len) {
            if (comma or groups == 0) return error.UnsupportedSvgPath;
            return groups;
        }
        if (arity(raw[at]) != null) {
            if (comma or (groups == 0 and std.ascii.toUpper(raw[at]) != 'M')) return error.UnsupportedSvgPath;
            current = raw[at];
            at += 1;
            skipSpace(raw, &at);
        }
        const command = current orelse return error.UnsupportedSvgPath;
        const n = arity(command).?;
        if (n == 0) current = null;
        var arguments: [7]f64 = @splat(0);
        for (0..n) |i| {
            if (i != 0) _ = skipSeparator(raw, &at);
            if (std.ascii.toUpper(command) == 'A' and (i == 3 or i == 4)) {
                if (at >= raw.len or (raw[at] != '0' and raw[at] != '1')) return error.UnsupportedSvgPath;
                if (capture) arguments[i] = @floatFromInt(raw[at] - '0');
                at += 1;
            } else {
                const number = try numeric(raw, &at);
                if (std.ascii.toUpper(command) == 'A' and (i == 0 or i == 1) and number < 0)
                    return error.UnsupportedSvgPath;
                if (capture) arguments[i] = number;
            }
        }
        if (groups == max_path_segments) return error.SvgPathLimit;
        if (capture) {
            if (groups >= scratch.len) return error.SvgPathLimit;
            scratch[groups] = .{ .command = @fromBackingInt(@intCast(command)), .arguments = arguments };
        }
        groups += 1;
        if (command == 'M' or command == 'm') current = if (command == 'M') 'L' else 'l';
    }
}

/// Narrow source predicate for an owned currentColor fill-path reset
/// lane. It never admits style, group effects, a viewport, or an action.
/// The caller still proves the sole direct path, absent inherited stroke,
/// actual color and CSS zero-reset scope before extraction/publication.
pub fn directOwnedCurrentColorFill(attributes: []const cascade.Attribute, scratch: []PathSegment) ![]const u8 {
    var path: ?[]const u8 = null;
    var saw_fill = false;
    for (attributes) |attribute| {
        if (keyword(attribute.name, "d")) {
            if (path != null) return error.UnsupportedSvgAttribute;
            path = attribute.value;
        } else if (keyword(attribute.name, "fill")) {
            if (saw_fill or !std.ascii.eqlIgnoreCase(attribute.value, "currentcolor"))
                return error.UnsupportedSvgAttribute;
            saw_fill = true;
        } else {
            return error.UnsupportedSvgAttribute;
        }
    }
    const d = path orelse return error.UnsupportedSvgPath;
    if (!saw_fill) return error.UnsupportedSvgFill;
    return closedOwnedPath(d, scratch);
}

fn closedOwnedPath(d: []const u8, scratch: []PathSegment) ![]const u8 {
    const segments = try decodePath(d, scratch);
    var contour: enum { closed, begun, drawn } = .closed;
    var found = false;
    for (segments) |segment| switch (segment.command) {
        .move, .move_relative => {
            if (contour != .closed) return error.UnsupportedSvgPath;
            contour = .begun;
        },
        .close, .close_relative => {
            if (contour != .drawn) return error.UnsupportedSvgPath;
            contour = .closed;
            found = true;
        },
        else => {
            if (contour == .closed) return error.UnsupportedSvgPath;
            contour = .drawn;
        },
    };
    if (!found or contour != .closed) return error.UnsupportedSvgPath;
    return d;
}

/// Exactly one presentation inheritance step; the shape supplies only d.
pub noinline fn isOwnedColorPathGroup(group: []const cascade.Attribute, path: []const cascade.Attribute) bool {
    if (group.len != 1 or !keyword(group[0].name, "fill") or !keyword(group[0].value, "currentColor") or
        path.len != 1 or !keyword(path[0].name, "d")) return false;
    var scratch: [max_path_segments]PathSegment = undefined;
    _ = closedOwnedPath(path[0].value, &scratch) catch return false;
    return true;
}

test "owned currentColor fill preserves the original translation closed contours" {
    const source = " M12.87 15.07l-2.54-2.51.03-.03c1.74-1.94 2.98-4.17 3.71-6.53H17V4h-7V2H8v2H1v1.99h11.17C11.5 7.92 10.44 9.75 9 11.35 8.07 10.32 7.3 9.19 6.69 8h-2c.73 1.63 1.73 3.17 2.98 4.56l-5.09 5.02L4 19l5-5 3.11 3.11.76-2.04zM18.5 10h-2L12 22h2l1.12-3h4.75L21 22h2l-4.5-12zm-2.62 7l1.62-4.33L19.12 17h-3.24z ";
    var scratch: [max_path_segments]PathSegment = undefined;
    try std.testing.expectEqualStrings(source, try directOwnedCurrentColorFill(&.{
        .{ .name = "d", .value = source },
        .{ .name = "fill", .value = "currentColor" },
    }, &scratch));
    for ([_]cascade.Attribute{ .{ .name = "stroke", .value = "currentColor" }, .{ .name = "transform", .value = "translate(1 2)" }, .{ .name = "style", .value = "fill:red" } }) |unsafe_attribute|
        try std.testing.expectError(error.UnsupportedSvgAttribute, directOwnedCurrentColorFill(&.{
            .{ .name = "d", .value = source }, .{ .name = "fill", .value = "currentColor" }, unsafe_attribute,
        }, &scratch));
    try std.testing.expectError(error.UnsupportedSvgPath, directOwnedCurrentColorFill(&.{
        .{ .name = "d", .value = "M0 0L2 2" }, .{ .name = "fill", .value = "currentColor" },
    }, &scratch));
}

fn unlinkOtherIds(doc: dom.Document, reader: AttributeReader, id: []const u8) !?usize {
    var target: ?usize = null;
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        for (reader.attrs(i)) |attr| {
            if (!keyword(attr.name, "id") or !keyword(attr.value, id)) continue;
            if (target != null) return error.AmbiguousSvgSymbol;
            target = i;
        }
    }
    return target;
}

const ShapeStyle = struct {
    shape_hint: cascade.SvgShapeRendering = .auto,
    presentation_hint: ?cascade.SvgShapeRendering = null,
    inherited_fill: Paint,
    inherited_rule: Rule,
    inherited_stroke: Paint = .none,
    inherited_width: f64 = 1,
    inherited_cap: Cap = .butt,
    inherited_join: Join = .miter,
};

fn attributeStyle(attr: cascade.Attribute, into: *ShapeStyle) !bool {
    if (keyword(attr.name, "stroke")) {
        into.inherited_stroke = try optionalPaint(attr.value);
        return true;
    }
    if (keyword(attr.name, "stroke-width")) {
        into.inherited_width = (try cascade.SvgStrokeWidth.parse(attr.value)).scalar;
        return true;
    }
    if (keyword(attr.name, "stroke-linecap")) {
        into.inherited_cap = std.meta.stringToEnum(Cap, attr.value) orelse return error.UnsupportedSvgAttribute;
        return true;
    }
    if (keyword(attr.name, "stroke-linejoin")) {
        into.inherited_join = std.meta.stringToEnum(Join, attr.value) orelse return error.UnsupportedSvgAttribute;
        return true;
    }
    if (keyword(attr.name, "fill")) {
        into.inherited_fill = try optionalPaint(attr.value);
        return true;
    }
    if (keyword(attr.name, "fill-rule")) {
        into.inherited_rule = try ruleOf(attr.value);
        return true;
    }
    return false;
}

/// Coordinates are in original SVG user space, not layout/device pixels.
/// Half units are required by the original moon's 354.5 component.
pub const Translation = packed struct(u32) {
    x_half: i16 = 0,
    y_half: i16 = 0,

    fn sum(a: Translation, b: Translation) !Translation {
        return .{
            .x_half = std.math.add(i16, a.x_half, b.x_half) catch return error.UnsupportedSvgAttribute,
            .y_half = std.math.add(i16, a.y_half, b.y_half) catch return error.UnsupportedSvgAttribute,
        };
    }
    pub fn active(self: Translation) bool {
        return self.x_half != 0 or self.y_half != 0;
    }
};

fn parseSourceTranslation(raw: []const u8) !Translation {
    if (!std.mem.startsWith(u8, raw, "translate(") or !std.mem.endsWith(u8, raw, ")"))
        return error.UnsupportedSvgAttribute;
    const args = raw[10 .. raw.len - 1];
    var at: usize = 0;
    skipSpace(args, &at);
    const x = try numeric(args, &at) * 2;
    const before = at;
    _ = skipSeparator(args, &at);
    if (at == before) return error.UnsupportedSvgAttribute;
    const y = try numeric(args, &at) * 2;
    skipSpace(args, &at);
    if (at != args.len or @abs(x) > 8192 or @abs(y) > 8192 or @trunc(x) != x or @trunc(y) != y)
        return error.UnsupportedSvgAttribute;
    return .{ .x_half = @intFromFloat(x), .y_half = @intFromFloat(y) };
}

pub fn hasSourceTranslate(attrs: []const cascade.Attribute) bool {
    for (attrs) |attr| if (keyword(attr.name, "transform")) return true;
    return false;
}

const TranslatedRole = enum { group, path, invisible_polygon };

fn translatedSourceRole(doc: dom.Document, reader: AttributeReader, node: usize, parent_style: ShapeStyle, parent_translate: Translation, color: cascade.Color, depth: u8, picture: *Picture) error{
    UnsupportedSvgAttribute,
    UnsupportedSvgNumber,
    UnsupportedSvgPath,
    UnsupportedSvgTopology,
    UnsupportedSvgFillRule,
    UnprovenSvgPrimitiveStyle,
    SvgPathLimit,
}!void {
    // Exactly two grouping levels, small ordered roster, no use or SVG
    // viewport recursion. Paint is committed only with the whole picture.
    if (depth > 2 or !reader.paints(node, null)) return error.UnprovenSvgPrimitiveStyle;
    const tag = doc.nodes[node].value;
    const role: TranslatedRole = if (keyword(tag, "g")) .group else if (keyword(tag, "path")) .path else if (keyword(tag, "polygon")) .invisible_polygon else return error.UnsupportedSvgTopology;
    var owned = parent_style;
    var shift: Translation = .{};
    var d: ?[]const u8 = null;
    var points: ?[]const u8 = null;
    var seen: u8 = 0;
    for (reader.attrs(node)) |attr| {
        const field: u8 = if (keyword(attr.name, "transform") and role != .invisible_polygon) 1 else if (keyword(attr.name, "fill") and role != .invisible_polygon) 2 else if (keyword(attr.name, "fill-rule") and role != .invisible_polygon) 4 else if (keyword(attr.name, "d") and role == .path) 8 else if (keyword(attr.name, "stroke") and role == .path) 16 else if (keyword(attr.name, "stroke-width") and role == .path) 32 else if (keyword(attr.name, "points") and role == .invisible_polygon) 64 else return error.UnsupportedSvgAttribute;
        if (seen & field != 0) return error.UnsupportedSvgAttribute;
        seen |= field;
        switch (field) {
            1 => shift = try parseSourceTranslation(attr.value),
            2 => owned.inherited_fill = if (keyword(attr.value, "currentColor")) .current_color else if (keyword(attr.value, "none")) .none else return error.UnsupportedSvgAttribute,
            4 => owned.inherited_rule = try ruleOf(attr.value),
            8 => d = attr.value,
            16 => owned.inherited_stroke = if (keyword(attr.value, "currentColor")) .current_color else return error.UnsupportedSvgAttribute,
            32 => owned.inherited_width = if (keyword(attr.value, "0.5")) 0.5 else if (keyword(attr.value, "0.25")) 0.25 else return error.UnsupportedSvgAttribute,
            64 => points = attr.value,
            else => unreachable,
        }
    }
    const translated = try parent_translate.sum(shift);
    if (role != .group and node + 1 < doc.nodes.len and doc.nodes[node + 1].parent == @as(u16, @intCast(node)))
        return error.UnsupportedSvgTopology;
    switch (role) {
        .group => {
            if (depth >= 2 or seen & 1 == 0) return error.UnsupportedSvgTopology;
            var children: u8 = 0;
            for (doc.nodes[node + 1 ..], node + 1..) |child, j| {
                if (child.parent != @as(u16, @intCast(node))) continue;
                if (child.kind == .text and onlySpace(child.value)) continue;
                if (child.kind != .element or children == 3) return error.UnsupportedSvgTopology;
                children += 1;
                try translatedSourceRole(doc, reader, j, owned, translated, color, depth + 1, picture);
            }
            if (children == 0) return error.UnsupportedSvgTopology;
        },
        .path => {
            if (owned.inherited_fill != .current_color or ((seen & 16 == 0) != (seen & 32 == 0)))
                return error.UnsupportedSvgAttribute;
            const data = d orelse return error.UnsupportedSvgPath;
            validatePath(data) catch return error.UnsupportedSvgPath;
            try picture.push(.{
                .data = data,
                .translation = translated,
                .rule = owned.inherited_rule,
                .paint = color,
                .stroke = if (owned.inherited_stroke == .current_color) .{ .ink = color, .width = owned.inherited_width, .cap = .butt, .join = .miter } else null,
            });
        },
        .invisible_polygon => {
            // This source node is genuinely present, but all ink is absent.
            // Keep its selector ancestry and prove all four source point pairs.
            if (owned.inherited_fill != .none or owned.inherited_stroke != .none) return error.UnsupportedSvgAttribute;
            const raw = points orelse return error.UnsupportedSvgAttribute;
            var at: usize = 0;
            skipSpace(raw, &at);
            for (0..8) |term| {
                if (term != 0) {
                    const before = at;
                    _ = skipSeparator(raw, &at);
                    if (before == at) return error.UnsupportedSvgAttribute;
                }
                _ = try numeric(raw, &at);
            }
            skipSpace(raw, &at);
            if (at != raw.len) return error.UnsupportedSvgAttribute;
        },
    }
}

test "owned translated path coordinates retain half units and reject non-translation" {
    const outer = try parseSourceTranslation("translate(-440 -200)");
    const inner = try parseSourceTranslation("translate(354.5 192)");
    try std.testing.expectEqual(Translation{ .x_half = -171, .y_half = -16 }, try outer.sum(inner));
    for ([_][]const u8{ "translate(2.25 1)", "translate(1 2) scale(2)", "rotate(45)", "translate(1)", "translate(1 2 3)" }) |negative|
        try std.testing.expectError(error.UnsupportedSvgAttribute, parseSourceTranslation(negative));
}

/// Resolve only an ordinary SVG host with immediate path children or one
/// local symbol use. No external references, filters, paint servers, style
/// attributes on the shape nodes, scripts, strings, raw markup, or actions.
pub fn extract(doc: dom.Document, reader: AttributeReader, host: usize, fill: Paint, stroke: Paint, stroke_width: f64, color: cascade.Color, implicit: Band) !Picture {
    var paint: ShapeStyle = .{ .inherited_fill = fill, .inherited_rule = .nonzero, .shape_hint = reader.host_parent_hint };
    var bounds = implicit;
    for (reader.attrs(host)) |attr| {
        if (keyword(attr.name, "viewBox")) bounds = try viewBox(attr.value) else if (keyword(attr.name, "xmlns")) {
            if (!keyword(attr.value, "http://www.w3.org/2000/svg")) return error.UnsupportedSvgNamespace;
        } else if (keyword(attr.name, "preserveAspectRatio")) {
            if (!keyword(attr.value, "xMidYMid meet")) return error.UnsupportedSvgViewport;
        } else if (keyword(attr.name, "focusable")) {
            if (!keyword(attr.value, "false")) return error.UnsupportedSvgAttribute;
        } else if (keyword(attr.name, "role")) {
            if (!keyword(attr.value, "img")) return error.UnsupportedSvgAttribute;
        } else if (!(try reader.acceptsStyle(attr, &paint)) and
            !keyword(attr.name, "id") and !keyword(attr.name, "width") and !keyword(attr.name, "height") and
            !keyword(attr.name, "class") and !keyword(attr.name, "aria-hidden") and
            !(reader.direct_path_fill != null and keyword(attr.name, "data-slot")) and
            !keyword(attr.name, "style")) return error.UnsupportedSvgAttribute;
    }
    // Author/computed host CSS already won over presentation attributes.
    // Use and path presentation inheritance can now override the host.
    try reader.stageHint(host, null, &paint);
    paint.inherited_fill = fill;
    paint.inherited_stroke = stroke;
    paint.inherited_width = stroke_width;
    var picture: Picture = .{ .view_box = bounds };
    if (reader.owned_translated_group) |group| {
        if (reader.hint != null) return error.UnprovenSvgPrimitiveStyle;
        if (stroke != .none or !hasSourceTranslate(reader.attrs(group))) return error.UnsupportedSvgTopology;
        try translatedSourceRole(doc, reader, group, paint, .{}, color, 0, &picture);
        if (picture.count == 0) return error.UnsupportedSvgTopology;
        return picture;
    }
    var saw_use = false;
    for (doc.nodes[host + 1 ..], host + 1..) |node, i| {
        if (node.parent != @as(u16, @intCast(host))) continue;
        if (node.kind == .text and onlySpace(node.value)) continue;
        if (node.kind != .element) return error.UnsupportedSvgTopology;
        if (keyword(node.value, "title") or keyword(node.value, "desc")) {
            // Descriptive metadata never paints a graphics box. Only passive
            // text contents are in scope; do not drop nested element effects.
            if (reader.attrs(i).len != 0) return error.UnsupportedSvgAttribute;
            for (doc.nodes[i + 1 ..]) |part| {
                if (part.parent != @as(u16, @intCast(i))) break;
                if (part.kind != .text) return error.UnsupportedSvgTopology;
            }
            continue;
        }
        if (keyword(node.value, "path")) {
            if (saw_use) return error.UnsupportedSvgTopology;
            try picture.push(try pathPrimitive(doc, reader, i, paint, color, null));
            continue;
        }
        if (keyword(node.value, "ellipse") or keyword(node.value, "circle")) {
            if (saw_use or reader.direct_path_fill != null) return error.UnsupportedSvgTopology;
            try picture.push(try ovalPrimitive(doc, reader, i, paint, color));
            continue;
        }
        if (keyword(node.value, "g")) {
            if (saw_use or reader.direct_path_fill != null or !reader.paints(i, null))
                return error.UnprovenSvgPrimitiveStyle;
            var inherited = paint;
            // No transforms, opacity, clip, IDs/classes, or other group effects:
            // these children stay ordered; only passive presentation inherits.
            for (reader.attrs(i)) |attr|
                if (!(try reader.acceptsStyle(attr, &inherited))) return error.UnsupportedSvgAttribute;
            try reader.stageHint(i, null, &inherited);
            if (reader.owned_color_path_group) |owned| {
                if (owned.group == i) {
                    // Sole grouping and bounded source syntax were bound
                    // by the fixed viewport owner. Keep original CSS chain
                    // and inherited presentation fill in the path painter.
                    if (stroke != .none or doc.nodes[owned.path].parent != @as(u16, @intCast(i)))
                        return error.UnsupportedSvgTopology;
                    try picture.push(try pathPrimitive(doc, reader, owned.path, inherited, color, null));
                    continue;
                }
            }
            const begin = picture.count;
            for (doc.nodes[i + 1 ..], i + 1..) |shape, j| {
                if (shape.parent != @as(u16, @intCast(i))) continue;
                if (shape.kind == .text and onlySpace(shape.value)) continue;
                if (shape.kind != .element or (!keyword(shape.value, "circle") and !keyword(shape.value, "ellipse")))
                    return error.UnsupportedSvgTopology;
                try picture.push(try ovalPrimitive(doc, reader, j, inherited, color));
            }
            if (begin == picture.count) return error.UnsupportedSvgTopology;
            continue;
        }
        if (!keyword(node.value, "use") or saw_use or picture.count != 0) return error.UnsupportedSvgTopology;
        saw_use = true;
        if (reader.hint != null) return error.UnprovenSvgPrimitiveStyle;
        if (!reader.paints(i, null)) return error.UnprovenSvgPrimitiveStyle;
        var use_style = paint;
        var href: ?[]const u8 = null;
        var xlink: ?[]const u8 = null;
        for (reader.attrs(i)) |attr| {
            if (keyword(attr.name, "href")) {
                if (href != null) return error.UnsupportedSvgAttribute;
                href = attr.value;
            } else if (keyword(attr.name, "xlink:href")) {
                if (xlink != null) return error.UnsupportedSvgAttribute;
                xlink = attr.value;
            } else if (!(try attributeStyle(attr, &use_style))) return error.UnsupportedSvgAttribute;
        }
        if (i + 1 < doc.nodes.len and doc.nodes[i + 1].parent == @as(u16, @intCast(i))) return error.UnsupportedSvgTopology;
        const local = href orelse xlink orelse continue; // Valid empty use.
        if (local.len < 2 or local[0] != '#' or !localName(local[1..])) return error.UnsupportedSvgReference;
        const target = (try unlinkOtherIds(doc, reader, local[1..])) orelse continue;
        if (!keyword(doc.nodes[target].value, "symbol")) return error.UnsupportedSvgReference;
        if (!reader.paints(target, i)) return error.UnprovenSvgPrimitiveStyle;
        const defs = doc.nodes[target].parent orelse return error.UnsupportedSvgTopology;
        if (!keyword(doc.nodes[defs].value, "svg")) return error.UnsupportedSvgTopology;
        var symbol_view_box: ?Band = null;
        for (reader.attrs(target)) |attr| {
            if (keyword(attr.name, "viewBox")) symbol_view_box = try viewBox(attr.value) else if (!keyword(attr.name, "id") and !(try attributeStyle(attr, &use_style)))
                return error.UnsupportedSvgAttribute;
        }
        // One nested viewport only. A use beneath an independent host
        // viewBox does not reduce to the same single transform.
        if (!std.meta.eql(bounds, implicit)) return error.UnsupportedSvgViewport;
        picture.view_box = symbol_view_box orelse return error.UnsupportedSvgViewBox;
        for (doc.nodes[target + 1 ..], target + 1..) |shape, j| {
            if (shape.parent != @as(u16, @intCast(target))) continue;
            if (shape.kind == .text and onlySpace(shape.value)) continue;
            if (shape.kind != .element or !keyword(shape.value, "path")) return error.UnsupportedSvgTopology;
            try picture.push(try pathPrimitive(doc, reader, j, use_style, color, i));
        }
    }
    return picture;
}

fn ovalNumber(raw: []const u8) !f64 {
    const part = dom.trim(raw);
    var at: usize = 0;
    const n = try numeric(part, &at);
    if (at != part.len or @abs(n) > 4096) return error.UnsupportedSvgAttribute;
    return n;
}

fn ovalPrimitive(doc: dom.Document, reader: AttributeReader, index: usize, inherited: ShapeStyle, color: cascade.Color) !Path {
    if ((index + 1 < doc.nodes.len and doc.nodes[index + 1].parent == @as(u16, @intCast(index))) or
        !reader.paints(index, null)) return error.UnprovenSvgPrimitiveStyle;
    const circle = keyword(doc.nodes[index].value, "circle");
    var style = inherited;
    var cx: ?f64 = null;
    var cy: ?f64 = null;
    var rx: ?f64 = null;
    var ry: ?f64 = null;
    var rotation: ?f64 = null;
    for (reader.attrs(index)) |attr| {
        const target: ?*?f64 =
            if (keyword(attr.name, "cx")) &cx else if (keyword(attr.name, "cy")) &cy else if (keyword(attr.name, if (circle) "r" else "rx")) &rx else if (!circle and keyword(attr.name, "ry")) &ry else null;
        if (target) |slot| {
            if (slot.* != null) return error.UnsupportedSvgAttribute;
            slot.* = try ovalNumber(attr.value);
        } else if (keyword(attr.name, "transform")) {
            const raw = dom.trim(attr.value);
            if (rotation != null or !std.mem.startsWith(u8, raw, "rotate(") or !std.mem.endsWith(u8, raw, ")"))
                return error.UnsupportedSvgAttribute;
            rotation = try ovalNumber(raw[7 .. raw.len - 1]);
            if (@abs(rotation.?) > 360) return error.UnsupportedSvgAttribute;
        } else if (!(try reader.acceptsStyle(attr, &style))) return error.UnsupportedSvgAttribute;
    }
    try reader.stageHint(index, null, &style);
    const x_radius = rx orelse return error.UnsupportedSvgAttribute;
    const y_radius = if (circle) x_radius else ry orelse return error.UnsupportedSvgAttribute;
    if (x_radius <= 0 or y_radius <= 0 or style.inherited_fill == .vector_lab or style.inherited_stroke == .vector_lab)
        return error.UnsupportedSvgAttribute;
    const stroke_ink = style.inherited_stroke.resolve(color);
    return .{
        .data = "",
        .shape_hint = style.shape_hint,
        .oval = .{
            .kind = if (circle) .circle else .ellipse,
            .cx = cx orelse 0,
            .cy = cy orelse 0,
            .rx = x_radius,
            .ry = y_radius,
            .origin_rotation = rotation,
        },
        .rule = style.inherited_rule,
        .paint = style.inherited_fill.resolve(color),
        .stroke = if (stroke_ink.a != 0 and style.inherited_width > 0) .{
            .ink = stroke_ink,
            .width = style.inherited_width,
            .cap = style.inherited_cap,
            .join = style.inherited_join,
        } else null,
    };
}

fn pathPrimitive(doc: dom.Document, reader: AttributeReader, index: usize, inherited: ShapeStyle, color: cascade.Color, cloned_under_use: ?usize) !Path {
    if (index + 1 < doc.nodes.len and doc.nodes[index + 1].parent == @as(u16, @intCast(index))) return error.UnsupportedSvgTopology;
    if (!reader.paints(index, cloned_under_use)) return error.UnprovenSvgPrimitiveStyle;
    var style = inherited;
    var geometry: ?[]const u8 = null;
    const live_fill = if (cloned_under_use == null) reader.direct_path_fill else null;
    for (reader.attrs(index)) |attr| {
        if (keyword(attr.name, "d")) {
            if (geometry != null) return error.UnsupportedSvgAttribute;
            geometry = attr.value;
        } else if (live_fill != null and keyword(attr.name, "clip-rule")) {
            // clip-rule selects a rule only inside clipping geometry. This
            // extractor proves an ordinary non-clipped direct paint path.
            _ = try ruleOf(attr.value);
        } else if (live_fill != null and keyword(attr.name, "class")) {
            // This caller still proves the complete selector set; a class
            // may select a real fill instead of being ignored as metadata.
            continue;
        } else if (!(try reader.acceptsStyle(attr, &style))) return error.UnsupportedSvgAttribute;
    }
    if (live_fill) |resolve| {
        if (try resolve(reader.ptr, index)) |ink| style.inherited_fill = ink;
    }
    try reader.stageHint(index, cloned_under_use, &style);
    const d = geometry orelse return error.UnsupportedSvgPath;
    try validatePath(d);
    const stroke_ink = style.inherited_stroke.resolve(color);
    return .{
        .data = d,
        .shape_hint = style.shape_hint,
        .rule = style.inherited_rule,
        .paint = style.inherited_fill.resolve(color),
        .vector_lab = if (style.inherited_fill == .vector_lab) style.inherited_fill.vector_lab else null,
        .stroke = if (stroke_ink.a != 0 and style.inherited_width > 0) .{
            .ink = stroke_ink,
            .width = style.inherited_width,
            .cap = style.inherited_cap,
            .join = style.inherited_join,
        } else null,
    };
}

test "packed numeric SVG commands include arc flags and repeated moves; no raw markup" {
    for ([_][]const u8{ "M0 0 1 2L4 5z", "M13.854 3.646a.5.5 0 0 1 0 .708l-7 7a.5.5 0 0 1-.708 0", "M1e-3.5 A2 3 0 10-4 -5z" }) |sample| try validatePath(sample);
    for ([_][]const u8{ "L1 2", "M1", "M1,2,", "M1 2Z 3", "M1 2A2 3 0 2 0 4 5", "M1 2A-2 3 0 1 0 4 5", "M0 0\"/><script>" }) |sample| {
        if (validatePath(sample)) |_| return error.BadSvgAccepted else |_| {}
    }
}

test "viewBox uses one centered contain transform" {
    const pic: Picture = .{ .view_box = try viewBox("-5, 3, 20, 10") };
    const got = try pic.fit(80, 80);
    try std.testing.expectEqual(Band{ .x = 20, .y = 8, .width = 4, .height = 4 }, got);
    try std.testing.expectError(error.UnsupportedSvgViewBox, viewBox("0 0 -1 28"));
    try std.testing.expectError(error.UnsupportedSvgViewBox, viewBox("0 0 1 20,"));
}

test "viewBox-only SVG width truncates exact ratio to LayoutUnit" {
    const rows = [_][2]u32{
        .{ 20 * 64, 10179 }, .{ 15 * 64, 7634 },       .{ 21 * 64, 167 * 64 },
        .{ 23 * 64, 11705 }, .{ 20 * 64 + 32, 10433 },
    };
    for (rows) |r| try std.testing.expectEqual(r[1], try integralViewBoxWidth64("0 0 167 21", r[0]));
    try std.testing.expectEqual(@as(u32, 10179), try integralViewBoxWidth64("8 9 167 21", 20 * 64));
    try std.testing.expectEqual(@as(u32, 160), try integralViewBoxWidth64("0 0 21 167", 20 * 64));
    try std.testing.expectError(error.UnsupportedSvgNumber, integralViewBoxWidth64("", 20 * 64));
    try std.testing.expectError(error.UnsupportedSvgViewport, integralViewBoxWidth64("0 0 167.1 21", 20 * 64));
    try std.testing.expectError(error.UnsupportedSvgViewport, integralViewBoxWidth64("0 0 1 32768", 20 * 64));
    try std.testing.expectError(error.UnsupportedSvgViewport, integralViewBoxWidth64("0 0 167 21", 0));
}

test "typed path shares repeats, implicit line commands, exponent and arc flags with validation" {
    const raw = "M0 0 1 2m-1.5.5 2e-1-4a.5.5 0 10-4 -5z";
    try validatePath(raw);
    var scratch: [6]PathSegment = undefined;
    const segments = try decodePath(raw, &scratch);
    try std.testing.expectEqual(@as(usize, 6), segments.len);
    const names = [_]PathCommand{ .move, .line, .move_relative, .line_relative, .arc_relative, .close_relative };
    for (segments, names) |segment, name| try std.testing.expectEqual(name, segment.command);
    try std.testing.expectEqualSlices(f64, &.{ 1, 2 }, segments[1].operands());
    try std.testing.expectEqualSlices(f64, &.{ 0.2, -4 }, segments[3].operands());
    try std.testing.expectEqualSlices(f64, &.{ 0.5, 0.5, 0, 1, 0, -4, -5 }, segments[4].operands());
    try std.testing.expectEqual(@as(usize, 0), segments[5].operands().len);
    try std.testing.expectError(error.SvgPathLimit, decodePath(raw, scratch[0..5]));
    try std.testing.expectError(error.UnsupportedSvgPath, decodePath("M0 0 A1 1 0 20 1 1", &scratch));
    try std.testing.expectError(error.UnsupportedSvgNumber, decodePath("M0 0 L32769 1", &scratch));
}

test "owned currentColor group preserves the exact original GitHub path" {
    const source = "M12 0c-6.626 0-12 5.373-12 12 0 5.302 3.438 9.8 8.207 11.387.599.111.793-.261.793-.577v-2.234c-3.338.726-4.033-1.416-4.033-1.416-.546-1.387-1.333-1.756-1.333-1.756-1.089-.745.083-.729.083-.729 1.205.084 1.839 1.237 1.839 1.237 1.07 1.834 2.807 1.304 3.492.997.107-.775.418-1.305.762-1.604-2.665-.305-5.467-1.334-5.467-5.931 0-1.311.469-2.381 1.236-3.221-.124-.303-.535-1.524.117-3.176 0 0 1.008-.322 3.301 1.23.957-.266 1.983-.399 3.003-.404 1.02.005 2.047.138 3.006.404 2.291-1.552 3.297-1.23 3.297-1.23.653 1.653.242 2.874.118 3.176.77.84 1.235 1.911 1.235 3.221 0 4.609-2.807 5.624-5.479 5.921.43.372.823 1.102.823 2.222v3.293c0 .319.192.694.801.576 4.765-1.589 8.199-6.086 8.199-11.386 0-6.627-5.373-12-12-12z";
    const group: []const cascade.Attribute = &.{.{ .name = "fill", .value = "currentColor" }};
    try std.testing.expect(isOwnedColorPathGroup(group, &.{.{ .name = "d", .value = source }}));
    try std.testing.expect(!isOwnedColorPathGroup(group, &.{.{ .name = "d", .value = source[0 .. source.len - 1] }}));
    try std.testing.expect(!isOwnedColorPathGroup(group, &.{ .{ .name = "d", .value = source }, .{ .name = "fill", .value = "currentColor" } }));
    try std.testing.expect(!isOwnedColorPathGroup(&.{.{ .name = "fill", .value = "red" }}, &.{.{ .name = "d", .value = source }}));
}
