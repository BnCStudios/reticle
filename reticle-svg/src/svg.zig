const std = @import("std");
const xml = @import("xml.zig");
const path = @import("path.zig");
const transform = @import("transform.zig");
const css_mod = @import("css");

/// The most dash lengths a `stroke-dasharray` keeps.
pub const max_dashes = 16;

pub const Limits = struct {
    max_input_bytes: usize = 512 * 1024,
    max_nodes: usize = 8_192,
    max_depth: usize = 64,
    max_attrs_per_node: usize = 64,
    max_use_depth: usize = 16,
    max_width: u32 = 2_048,
    max_height: u32 = 2_048,
    max_viewbox_dim: f32 = 100_000.0,
    max_segments_per_curve: usize = 64,
    max_total_points: usize = 32_768,
    max_stops: usize = 32,
    /// Elements drawn, counting each `use` and each clip path child again, and
    /// each element measured for a clip path in bounding box units.
    max_render_ops: usize = 4_096,
    /// Path commands in one `d` attribute.
    max_path_commands: usize = 65_536,
    /// Width times height of the output.
    max_pixels: usize = 2_048 * 2_048,
    /// Pixels of all opacity layers held at once. A layer covers what is drawn in it.
    max_layer_pixels: usize = 4 * 2_048 * 2_048,
    /// Work of one render: eight units for each byte of attribute text each time
    /// its element is read, one for each edge, for each row a shape covers the
    /// picture width and four samples of every edge, and each clip mask's size.
    /// Strokes add eight units for each step along a dash pattern, and eight and
    /// the points for each polygon. Layers add their size when they are allocated
    /// and when they are composited.
    max_raster_work: u64 = 1 << 30,

    pub fn xmlLimits(self: Limits) xml.XmlLimits {
        return .{
            .max_input_bytes = self.max_input_bytes,
            .max_nodes = self.max_nodes,
            .max_depth = self.max_depth,
            .max_attrs_per_node = self.max_attrs_per_node,
        };
    }

    pub fn pathLimits(self: Limits) path.PathLimits {
        return .{
            .max_segments_per_curve = self.max_segments_per_curve,
            .max_total_points = self.max_total_points,
            .max_commands = self.max_path_commands,
        };
    }
};

pub const SvgError = error{
    MissingSvgRoot,
    DimensionLimitExceeded,
    InvalidViewBox,
    UseCycleDetected,
    UseDepthExceeded,
    RenderOpLimitExceeded,
    RenderWorkLimitExceeded,
    LayerLimitExceeded,
    PointLimitExceeded,
    CommandLimitExceeded,
    OutOfMemory,
} || xml.XmlError;

pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    pub const black: Color = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    pub const white: Color = .{ .r = 255, .g = 255, .b = 255, .a = 255 };
    pub const transparent: Color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
};

pub const Paint = union(enum) {
    none,
    color: Color,
    url: []const u8,
};

pub const LineCap = enum {
    butt,
    round,
    square,
};

pub const LineJoin = enum {
    miter,
    round,
    bevel,
};

pub const FillRule = enum {
    nonzero,
    evenodd,
};

/// A number of user units, or a share of a length that is known later.
pub const Length = struct {
    /// A share is a fraction: `50%` is 0.5.
    value: f32,
    percent: bool = false,

    pub fn of(self: Length, reference: f32) f32 {
        return if (self.percent) self.value * reference else self.value;
    }
};

pub const DashArray = struct {
    values: [max_dashes]Length = @splat(.{ .value = 0.0 }),
    len: usize = 0,
    offset: Length = .{ .value = 0.0 },

    /// Percentages are shares of `diagonal`, as `Size.diagonal` gives it.
    pub fn resolve(self: *const DashArray, diagonal: f32) Dashes {
        var out: Dashes = .{ .len = self.len, .offset = self.offset.of(diagonal) };
        for (self.values[0..self.len], out.values[0..self.len]) |from, *to| to.* = from.of(diagonal);
        return out;
    }

    /// A list of lengths, or null if one of them is negative or not a length.
    /// Those beyond `max_dashes` are checked and dropped.
    fn parseValues(self: *const DashArray, raw: []const u8) ?DashArray {
        var out: DashArray = .{ .offset = self.offset };
        var parts = std.mem.splitScalar(u8, raw, ',');
        while (parts.next()) |part| {
            var words = std.mem.tokenizeAny(u8, part, " \t\n\r");
            if (words.peek() == null) return null;
            while (words.next()) |word| {
                const length = parseDashLength(word) orelse return null;
                if (!(length.value >= 0.0)) return null;
                if (out.len == out.values.len) continue;
                out.values[out.len] = length;
                out.len += 1;
            }
        }
        return out;
    }
};

/// Dash lengths in user units.
pub const Dashes = struct {
    values: [max_dashes]f32 = @splat(0.0),
    len: usize = 0,
    offset: f32 = 0.0,
};

pub const Presentation = struct {
    fill: Paint = .{ .color = Color.black },
    stroke: Paint = .none,
    stroke_width: f32 = 1.0,
    stroke_linecap: LineCap = .butt,
    stroke_linejoin: LineJoin = .miter,
    stroke_miterlimit: f32 = 4.0,
    stroke_dasharray: DashArray = .{},
    fill_rule: FillRule = .nonzero,
    opacity: f32 = 1.0,
    fill_opacity: f32 = 1.0,
    stroke_opacity: f32 = 1.0,
    clip_path: ?[]const u8 = null,
    color: Color = Color.black,
    /// False hides the element and everything in it.
    displayed: bool = true,
    /// Inherited, but a child may turn it on again.
    visible: bool = true,

    pub fn inherit(parent: Presentation, node: xml.Node) Presentation {
        var p = parent;
        // Group opacity multiplies at draw time rather than cascading as an inherited attribute.
        p.opacity = 1.0;
        p.clip_path = null;
        p.displayed = true;

        // `color` first, so that `currentColor` does not depend on attribute order.
        const style = node.getAttr("style");
        for (node.attrs) |a| {
            if (isColorName(a.name)) p.applyAttr(a.name, a.value);
        }
        if (style) |style_str| p.applyDeclarations(style_str, true);
        for (node.attrs) |a| {
            if (!isColorName(a.name)) p.applyAttr(a.name, a.value);
        }
        if (style) |style_str| p.applyDeclarations(style_str, false);
        return p;
    }

    pub fn applyStyle(self: *Presentation, style_str: []const u8) void {
        self.applyDeclarations(style_str, true);
        self.applyDeclarations(style_str, false);
    }

    fn isColorName(name: []const u8) bool {
        return std.ascii.eqlIgnoreCase(name, "color");
    }

    /// Applies either the `color` declarations or all the others.
    fn applyDeclarations(self: *Presentation, style_str: []const u8, colors: bool) void {
        var it = std.mem.splitScalar(u8, style_str, ';');
        while (it.next()) |decl| {
            const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
            const name = trimWs(decl[0..colon]);
            const val = trimWs(decl[colon + 1 ..]);
            if (name.len > 0 and val.len > 0 and isColorName(name) == colors) {
                self.applyAttr(name, val);
            }
        }
    }

    pub fn applyAttr(self: *Presentation, name: []const u8, raw: []const u8) void {
        const val = trimWs(raw);
        if (std.ascii.eqlIgnoreCase(name, "color")) {
            if (parseColorIn(val, self.color)) |c| self.color = c;
        } else if (std.ascii.eqlIgnoreCase(name, "display")) {
            if (parseDisplay(val)) |v| self.displayed = v;
        } else if (std.ascii.eqlIgnoreCase(name, "visibility")) {
            if (parseVisibility(val)) |v| self.visible = v;
        } else if (std.ascii.eqlIgnoreCase(name, "fill")) {
            if (parsePaint(val, self.color)) |pt| self.fill = pt;
        } else if (std.ascii.eqlIgnoreCase(name, "stroke")) {
            if (parsePaint(val, self.color)) |pt| self.stroke = pt;
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-width")) {
            if (parseLength(val)) |v| {
                if (v >= 0.0 and std.math.isFinite(v)) self.stroke_width = v;
            }
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-linecap")) {
            if (std.ascii.eqlIgnoreCase(val, "butt")) self.stroke_linecap = .butt else if (std.ascii.eqlIgnoreCase(val, "round")) self.stroke_linecap = .round else if (std.ascii.eqlIgnoreCase(val, "square")) self.stroke_linecap = .square;
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-linejoin")) {
            if (std.ascii.eqlIgnoreCase(val, "miter")) self.stroke_linejoin = .miter else if (std.ascii.eqlIgnoreCase(val, "round")) self.stroke_linejoin = .round else if (std.ascii.eqlIgnoreCase(val, "bevel")) self.stroke_linejoin = .bevel;
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-miterlimit")) {
            if (parseLength(val)) |v| {
                if (v >= 1.0 and std.math.isFinite(v)) self.stroke_miterlimit = v;
            }
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-dasharray")) {
            if (std.ascii.eqlIgnoreCase(val, "none")) {
                self.stroke_dasharray.len = 0;
            } else if (self.stroke_dasharray.parseValues(val)) |dashes| {
                self.stroke_dasharray = dashes;
            }
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-dashoffset")) {
            if (parseLengthOrShare(val)) |v| {
                if (std.math.isFinite(v.value)) self.stroke_dasharray.offset = v;
            }
        } else if (std.ascii.eqlIgnoreCase(name, "fill-rule")) {
            if (std.ascii.eqlIgnoreCase(val, "evenodd")) self.fill_rule = .evenodd else if (std.ascii.eqlIgnoreCase(val, "nonzero")) self.fill_rule = .nonzero;
        } else if (std.ascii.eqlIgnoreCase(name, "opacity")) {
            if (parseLength(val)) |v| self.opacity = std.math.clamp(v, 0.0, 1.0);
        } else if (std.ascii.eqlIgnoreCase(name, "fill-opacity")) {
            if (parseLength(val)) |v| self.fill_opacity = std.math.clamp(v, 0.0, 1.0);
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-opacity")) {
            if (parseLength(val)) |v| self.stroke_opacity = std.math.clamp(v, 0.0, 1.0);
        } else if (std.ascii.eqlIgnoreCase(name, "clip-path")) {
            if (std.ascii.eqlIgnoreCase(val, "none")) {
                self.clip_path = null;
            } else if (parseUrlRef(val)) |ref| {
                self.clip_path = ref;
            }
        }
    }
};

pub const GradientStop = struct {
    offset: f32,
    color: Color,
    opacity: f32 = 1.0,
};

pub const GradientUnits = enum {
    object_bounding_box,
    user_space_on_use,
};

pub const SpreadMethod = enum {
    pad,
    reflect,
    repeat,
};

pub const GradientKind = enum {
    linear,
    radial,
};

pub const Gradient = struct {
    kind: GradientKind,
    units: GradientUnits = .object_bounding_box,
    spread: SpreadMethod = .pad,
    transform: transform.Matrix = transform.Matrix.identity,
    stops: []GradientStop = &.{},
    x1: Length = .{ .value = 0.0, .percent = true },
    y1: Length = .{ .value = 0.0, .percent = true },
    x2: Length = .{ .value = 1.0, .percent = true },
    y2: Length = .{ .value = 0.0, .percent = true },
    cx: Length = .{ .value = 0.5, .percent = true },
    cy: Length = .{ .value = 0.5, .percent = true },
    r: Length = .{ .value = 0.5, .percent = true },
    /// Null is the center.
    fx: ?Length = null,
    fy: ?Length = null,
};

pub const ViewBox = struct {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
};

pub const Align = enum {
    none,
    x_min_y_min,
    x_mid_y_min,
    x_max_y_min,
    x_min_y_mid,
    x_mid_y_mid,
    x_max_y_mid,
    x_min_y_max,
    x_mid_y_max,
    x_max_y_max,
};

pub const MeetOrSlice = enum {
    meet,
    slice,
};

pub const PreserveAspectRatio = struct {
    align_mode: Align = .x_mid_y_mid,
    meet_or_slice: MeetOrSlice = .meet,

    pub fn parse(raw: []const u8) PreserveAspectRatio {
        var out: PreserveAspectRatio = .{};
        var it = std.mem.tokenizeAny(u8, raw, " \t\n\r");
        const first = it.next() orelse return out;
        if (std.ascii.eqlIgnoreCase(first, "none")) {
            out.align_mode = .none;
        } else if (std.ascii.eqlIgnoreCase(first, "xMinYMin")) {
            out.align_mode = .x_min_y_min;
        } else if (std.ascii.eqlIgnoreCase(first, "xMidYMin")) {
            out.align_mode = .x_mid_y_min;
        } else if (std.ascii.eqlIgnoreCase(first, "xMaxYMin")) {
            out.align_mode = .x_max_y_min;
        } else if (std.ascii.eqlIgnoreCase(first, "xMinYMid")) {
            out.align_mode = .x_min_y_mid;
        } else if (std.ascii.eqlIgnoreCase(first, "xMidYMid")) {
            out.align_mode = .x_mid_y_mid;
        } else if (std.ascii.eqlIgnoreCase(first, "xMaxYMid")) {
            out.align_mode = .x_max_y_mid;
        } else if (std.ascii.eqlIgnoreCase(first, "xMinYMax")) {
            out.align_mode = .x_min_y_max;
        } else if (std.ascii.eqlIgnoreCase(first, "xMidYMax")) {
            out.align_mode = .x_mid_y_max;
        } else if (std.ascii.eqlIgnoreCase(first, "xMaxYMax")) {
            out.align_mode = .x_max_y_max;
        }

        if (it.next()) |second| {
            if (std.ascii.eqlIgnoreCase(second, "slice")) {
                out.meet_or_slice = .slice;
            } else if (std.ascii.eqlIgnoreCase(second, "meet")) {
                out.meet_or_slice = .meet;
            }
        }
        return out;
    }

    pub fn computeMatrix(self: PreserveAspectRatio, vb: ViewBox, dst_w: f32, dst_h: f32) transform.Matrix {
        if (vb.width <= 0 or vb.height <= 0 or dst_w <= 0 or dst_h <= 0) {
            return transform.Matrix.identity;
        }
        var sx = dst_w / vb.width;
        var sy = dst_h / vb.height;
        if (self.align_mode != .none) {
            const s = if (self.meet_or_slice == .slice) @max(sx, sy) else @min(sx, sy);
            sx = s;
            sy = s;
        }

        const extra_x = dst_w - vb.width * sx;
        const extra_y = dst_h - vb.height * sy;

        const tx: f32 = switch (self.align_mode) {
            .none, .x_min_y_min, .x_min_y_mid, .x_min_y_max => 0.0,
            .x_mid_y_min, .x_mid_y_mid, .x_mid_y_max => extra_x * 0.5,
            .x_max_y_min, .x_max_y_mid, .x_max_y_max => extra_x,
        };
        const ty: f32 = switch (self.align_mode) {
            .none, .x_min_y_min, .x_mid_y_min, .x_max_y_min => 0.0,
            .x_min_y_mid, .x_mid_y_mid, .x_max_y_mid => extra_y * 0.5,
            .x_min_y_max, .x_mid_y_max, .x_max_y_max => extra_y,
        };

        return transform.Matrix.translate(tx, ty)
            .multiply(transform.Matrix.scale(sx, sy))
            .multiply(transform.Matrix.translate(-vb.x, -vb.y));
    }
};

pub const Document = struct {
    xml_doc: xml.Document,
    arena: std.heap.ArenaAllocator,
    root_idx: usize,
    id_map: std.StringHashMapUnmanaged(usize) = .{},
    gradients: std.StringHashMapUnmanaged(Gradient) = .{},
    width: f32,
    height: f32,
    /// What the root says of its size, if that does not depend on where the image is shown.
    natural_width: ?f32,
    natural_height: ?f32,
    view_box: ?ViewBox,
    preserve_aspect_ratio: PreserveAspectRatio,
    limits: Limits,

    pub fn deinit(self: *Document) void {
        self.arena.deinit();
        self.xml_doc.deinit();
    }

    pub fn getNodeById(self: *const Document, id: []const u8) ?usize {
        return self.id_map.get(id);
    }

    pub fn getGradient(self: *const Document, id: []const u8) ?Gradient {
        return self.gradients.get(id);
    }

    /// The user space that percentages of shapes refer to.
    pub fn viewport(self: *const Document) Size {
        return if (self.view_box) |vb|
            .{ .width = vb.width, .height = vb.height }
        else
            .{ .width = self.width, .height = self.height };
    }
};

pub const Size = struct {
    width: f32,
    height: f32,

    /// SVG's reference for a length with no direction: the diagonal over root two.
    pub fn diagonal(self: Size) f32 {
        // The square of a large size only fits into double precision.
        const w: f64 = self.width;
        const h: f64 = self.height;
        return @floatCast(@sqrt((w * w + h * h) * 0.5));
    }
};

pub fn parseDocument(allocator: std.mem.Allocator, source: []const u8, limits: Limits) SvgError!Document {
    var xml_doc = try xml.parse(allocator, source, limits.xmlLimits());
    errdefer xml_doc.deinit();

    const root_idx = xml_doc.root orelse return error.MissingSvgRoot;
    const root_node = xml_doc.nodes[root_idx];
    if (!std.ascii.eqlIgnoreCase(localTag(root_node.tag), "svg")) {
        return error.MissingSvgRoot;
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const aa = arena.allocator();

    var id_map: std.StringHashMapUnmanaged(usize) = .{};
    for (xml_doc.nodes, 0..) |node, idx| {
        if (node.getAttr("id")) |id| {
            if (id.len > 0) {
                try id_map.put(aa, id, idx);
            }
        }
    }

    var view_box: ?ViewBox = null;
    if (root_node.getAttr("viewBox")) |vb_str| {
        view_box = parseViewBox(vb_str) orelse return error.InvalidViewBox;
        const vb = view_box.?;
        if (vb.width <= 0 or vb.height <= 0 or
            !std.math.isFinite(vb.x) or !std.math.isFinite(vb.y) or
            !std.math.isFinite(vb.width) or !std.math.isFinite(vb.height) or
            vb.width > limits.max_viewbox_dim or vb.height > limits.max_viewbox_dim)
        {
            return error.DimensionLimitExceeded;
        }
    }

    const par: PreserveAspectRatio = if (root_node.getAttr("preserveAspectRatio")) |s|
        PreserveAspectRatio.parse(s)
    else
        .{};

    var width: f32 = if (view_box) |vb| vb.width else 100.0;
    var height: f32 = if (view_box) |vb| vb.height else 100.0;
    const natural_width = try rootLength(root_node.getAttr("width"));
    const natural_height = try rootLength(root_node.getAttr("height"));
    if (natural_width) |w| {
        width = w;
        if (view_box) |vb| height = w * (vb.height / vb.width);
    }
    if (natural_height) |h| {
        height = h;
        if (natural_width == null) if (view_box) |vb| {
            width = h * (vb.width / vb.height);
        };
    }

    var gradients: std.StringHashMapUnmanaged(Gradient) = .{};
    var bases: GradientBases = .empty;
    for (xml_doc.nodes) |node| {
        const tag = localTag(node.tag);
        const kind: ?GradientKind = if (std.ascii.eqlIgnoreCase(tag, "linearGradient"))
            .linear
        else if (std.ascii.eqlIgnoreCase(tag, "radialGradient"))
            .radial
        else
            null;
        if (kind == null) continue;
        const id = node.getAttr("id") orelse continue;
        if (id.len == 0) continue;

        const g = try parseGradient(aa, &xml_doc, &id_map, &bases, node, kind.?, limits);
        try gradients.put(aa, id, g);
    }

    return .{
        .xml_doc = xml_doc,
        .arena = arena,
        .root_idx = root_idx,
        .id_map = id_map,
        .gradients = gradients,
        .width = width,
        .height = height,
        .natural_width = natural_width,
        .natural_height = natural_height,
        .view_box = view_box,
        .preserve_aspect_ratio = par,
        .limits = limits,
    };
}

/// Referenced gradients by node and by the kind that reads them. Each is read
/// once, however many gradients refer to it.
const GradientBases = std.AutoHashMapUnmanaged(struct { usize, GradientKind }, Gradient);

fn parseGradient(
    aa: std.mem.Allocator,
    xml_doc: *const xml.Document,
    id_map: *const std.StringHashMapUnmanaged(usize),
    bases: *GradientBases,
    node: xml.Node,
    kind: GradientKind,
    limits: Limits,
) !Gradient {
    var g = Gradient{ .kind = kind };

    // An optional href/xlink:href parent gradient is followed once, not as a chain.
    if (node.getAttr("href") orelse node.getAttr("xlink:href")) |href| {
        if (href.len > 1 and href[0] == '#') {
            if (id_map.get(href[1..])) |ref_idx| {
                const entry = try bases.getOrPut(aa, .{ ref_idx, kind });
                if (!entry.found_existing) {
                    var base = Gradient{ .kind = kind };
                    applyGradientAttrs(&base, xml_doc.nodes[ref_idx]);
                    base.stops = try readStops(aa, xml_doc, xml_doc.nodes[ref_idx], limits.max_stops);
                    entry.value_ptr.* = base;
                }
                g = entry.value_ptr.*;
            }
        }
    }
    applyGradientAttrs(&g, node);

    // Stops of its own replace the referenced ones.
    const own = try readStops(aa, xml_doc, node, limits.max_stops);
    if (own.len > 0) g.stops = own;
    return g;
}

/// The stops of a gradient element. An offset below one before it is raised to that one.
fn readStops(
    aa: std.mem.Allocator,
    xml_doc: *const xml.Document,
    node: xml.Node,
    max_stops: usize,
) ![]GradientStop {
    var stops: std.ArrayList(GradientStop) = .empty;
    try collectStops(aa, xml_doc, node, &stops, max_stops);

    var highest: f32 = 0.0;
    for (stops.items) |*stop| {
        highest = @max(highest, stop.offset);
        stop.offset = highest;
    }
    return stops.toOwnedSlice(aa);
}

fn applyGradientAttrs(g: *Gradient, node: xml.Node) void {
    if (node.getAttr("gradientUnits")) |u| {
        if (std.ascii.eqlIgnoreCase(u, "userSpaceOnUse")) {
            g.units = .user_space_on_use;
        } else if (std.ascii.eqlIgnoreCase(u, "objectBoundingBox")) {
            g.units = .object_bounding_box;
        }
    }
    if (node.getAttr("spreadMethod")) |sm| {
        if (std.ascii.eqlIgnoreCase(sm, "reflect")) {
            g.spread = .reflect;
        } else if (std.ascii.eqlIgnoreCase(sm, "repeat")) {
            g.spread = .repeat;
        } else if (std.ascii.eqlIgnoreCase(sm, "pad")) {
            g.spread = .pad;
        }
    }
    if (node.getAttr("gradientTransform")) |t| {
        g.transform = transform.Matrix.parseList(t);
    }
    if (g.kind == .linear) {
        readCoord(node, "x1", &g.x1);
        readCoord(node, "y1", &g.y1);
        readCoord(node, "x2", &g.x2);
        readCoord(node, "y2", &g.y2);
    } else {
        readCoord(node, "cx", &g.cx);
        readCoord(node, "cy", &g.cy);
        readCoord(node, "r", &g.r);
        g.r.value = @max(0.0, g.r.value);
        if (attrCoord(node, "fx")) |v| g.fx = v;
        if (attrCoord(node, "fy")) |v| g.fy = v;
    }
}

fn attrCoord(node: xml.Node, name: []const u8) ?Length {
    return parseLengthOrShare(node.getAttr(name) orelse return null);
}

fn readCoord(node: xml.Node, name: []const u8, out: *Length) void {
    if (attrCoord(node, name)) |v| out.* = v;
}

fn collectStops(
    aa: std.mem.Allocator,
    xml_doc: *const xml.Document,
    node: xml.Node,
    out: *std.ArrayList(GradientStop),
    max_stops: usize,
) !void {
    var child_opt = node.first_child;
    while (child_opt) |cidx| : (child_opt = xml_doc.nodes[cidx].next_sibling) {
        if (out.items.len >= max_stops) break;
        const cnode = xml_doc.nodes[cidx];
        if (!std.ascii.eqlIgnoreCase(localTag(cnode.tag), "stop")) continue;

        var offset: f32 = 0.0;
        var color: Color = Color.black;
        var opacity: f32 = 1.0;

        if (cnode.getAttr("offset")) |os| {
            if (parseCoordOrPercent(os)) |v| offset = std.math.clamp(v, 0.0, 1.0);
        }
        if (cnode.getAttr("stop-color")) |cs| {
            if (parseColor(cs)) |c| color = c;
        }
        if (cnode.getAttr("stop-opacity")) |ops| {
            if (parseLength(ops)) |v| opacity = std.math.clamp(v, 0.0, 1.0);
        }
        if (cnode.getAttr("style")) |style_str| {
            var it = std.mem.splitScalar(u8, style_str, ';');
            while (it.next()) |decl| {
                const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
                const k = trimWs(decl[0..colon]);
                const v = trimWs(decl[colon + 1 ..]);
                if (std.ascii.eqlIgnoreCase(k, "stop-color")) {
                    if (parseColor(v)) |c| color = c;
                } else if (std.ascii.eqlIgnoreCase(k, "stop-opacity")) {
                    if (parseLength(v)) |op| opacity = std.math.clamp(op, 0.0, 1.0);
                }
            }
        }
        try out.append(aa, .{ .offset = offset, .color = color, .opacity = opacity });
    }
}

pub fn localTag(tag: []const u8) []const u8 {
    if (std.mem.indexOfScalar(u8, tag, ':')) |idx| return tag[idx + 1 ..];
    return tag;
}

pub fn parseViewBox(raw: []const u8) ?ViewBox {
    var i: usize = 0;
    const x = path.readFloat(raw, &i) orelse return null;
    const y = path.readFloat(raw, &i) orelse return null;
    const w = path.readFloat(raw, &i) orelse return null;
    const h = path.readFloat(raw, &i) orelse return null;
    return .{ .x = x, .y = y, .width = w, .height = h };
}

pub fn parseLength(raw: []const u8) ?f32 {
    const s = trimWs(raw);
    if (s.len == 0) return null;
    var i: usize = 0;
    const val = path.readFloat(s, &i) orelse return null;
    const unit = trimWs(s[i..]);
    if (std.mem.eql(u8, unit, "%")) return val * 0.01;
    return val * (unitSize(unit) orelse 1.0);
}

/// User units in one of `unit`, or null for a unit that is not absolute.
fn unitSize(unit: []const u8) ?f32 {
    if (unit.len == 0 or std.ascii.eqlIgnoreCase(unit, "px")) return 1.0;
    if (std.ascii.eqlIgnoreCase(unit, "pt")) return 96.0 / 72.0;
    if (std.ascii.eqlIgnoreCase(unit, "pc")) return 16.0;
    if (std.ascii.eqlIgnoreCase(unit, "in")) return 96.0;
    if (std.ascii.eqlIgnoreCase(unit, "cm")) return 96.0 / 2.54;
    if (std.ascii.eqlIgnoreCase(unit, "mm")) return 96.0 / 25.4;
    return null;
}

/// A length that keeps `%` for later.
pub fn parseLengthOrShare(raw: []const u8) ?Length {
    return .{ .value = parseLength(raw) orelse return null, .percent = isPercent(raw) };
}

/// One entry of a dash list: a finite number with an absolute unit, `%` or none.
fn parseDashLength(word: []const u8) ?Length {
    var i: usize = 0;
    const val = path.readFloat(word, &i) orelse return null;
    const unit = word[i..];
    const out: Length = if (std.mem.eql(u8, unit, "%"))
        .{ .value = val * 0.01, .percent = true }
    else
        .{ .value = val * (unitSize(unit) orelse return null) };
    return if (std.math.isFinite(out.value)) out else null;
}

/// Whether something with this `display` is there, or null for no such value.
fn parseDisplay(val: []const u8) ?bool {
    if (std.ascii.eqlIgnoreCase(val, "none")) return false;
    // What is `inherit` has a parent that is displayed.
    const shown = [_][]const u8{
        "inline",             "block",               "contents",            "flow-root",     "inline-block",
        "flex",               "inline-flex",         "grid",                "inline-grid",   "list-item",
        "table",              "inline-table",        "table-row",           "table-cell",    "table-row-group",
        "table-header-group", "table-footer-group",  "table-column",        "table-caption", "table-column-group",
        "run-in",             "flow",                "math",                "ruby",          "ruby-base",
        "ruby-text",          "ruby-base-container", "ruby-text-container", "compact",       "marker",
        "inherit",            "initial",             "unset",               "revert",        "revert-layer",
    };
    for (shown) |keyword| if (std.ascii.eqlIgnoreCase(val, keyword)) return true;
    return null;
}

/// Whether something of this `visibility` shows, or null for no such value.
fn parseVisibility(val: []const u8) ?bool {
    if (std.ascii.eqlIgnoreCase(val, "visible")) return true;
    if (std.ascii.eqlIgnoreCase(val, "hidden") or std.ascii.eqlIgnoreCase(val, "collapse")) return false;
    return null;
}

/// The visibility an element sets for itself, or null if it inherits it.
pub fn ownVisibility(node: xml.Node) ?bool {
    var out: ?bool = null;
    if (node.getAttr("visibility")) |raw| out = parseVisibility(trimWs(raw));
    var it = std.mem.splitScalar(u8, node.getAttr("style") orelse "", ';');
    while (it.next()) |decl| {
        const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
        if (!std.ascii.eqlIgnoreCase(trimWs(decl[0..colon]), "visibility")) continue;
        if (parseVisibility(trimWs(decl[colon + 1 ..]))) |v| out = v;
    }
    return out;
}

fn rootLength(raw: ?[]const u8) SvgError!?f32 {
    const s = trimWs(raw orelse return null);
    if (std.mem.endsWith(u8, s, "%")) return null;
    const v = parseLength(s) orelse return null;
    return if (std.math.isFinite(v) and v > 0) v else error.DimensionLimitExceeded;
}

/// A length in which `%` is a share of `reference`.
pub fn parseLengthOf(raw: []const u8, reference: f32) ?f32 {
    const value = parseLength(raw) orelse return null;
    return if (isPercent(raw)) value * reference else value;
}

fn isPercent(raw: []const u8) bool {
    return std.mem.endsWith(u8, trimWs(raw), "%");
}

/// Rounds to a byte. Values outside 0..255 are clamped and NaN is 0.
pub fn toByte(value: f32) u8 {
    if (!(value > 0.0)) return 0;
    if (value >= 255.0) return 255;
    return @intFromFloat(std.math.round(value));
}

pub fn parseCoordOrPercent(raw: []const u8) ?f32 {
    const s = trimWs(raw);
    if (s.len == 0) return null;
    var i: usize = 0;
    const val = path.readFloat(s, &i) orelse return null;
    const unit = trimWs(s[i..]);
    if (std.mem.eql(u8, unit, "%")) return val * 0.01;
    return val;
}

pub fn parseUrlRef(raw: []const u8) ?[]const u8 {
    const s = trimWs(raw);
    if (s.len < 6) return null;
    if (!std.ascii.startsWithIgnoreCase(s, "url(")) return null;
    const close = std.mem.lastIndexOfScalar(u8, s, ')') orelse return null;
    var inner = trimWs(s[4..close]);
    if (inner.len >= 2 and ((inner[0] == '"' and inner[inner.len - 1] == '"') or
        (inner[0] == '\'' and inner[inner.len - 1] == '\'')))
    {
        inner = trimWs(inner[1 .. inner.len - 1]);
    }
    if (inner.len >= 2 and inner[0] == '#') return inner[1..];
    return null;
}

pub fn parsePaint(raw: []const u8, current_color: Color) ?Paint {
    const s = trimWs(raw);
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "none")) return .none;
    if (std.ascii.eqlIgnoreCase(s, "currentColor")) return .{ .color = current_color };
    if (parseUrlRef(s)) |id| return .{ .url = id };
    if (parseColor(s)) |c| return .{ .color = c };
    return null;
}

/// A CSS color. `currentColor` is black here.
pub fn parseColor(raw: []const u8) ?Color {
    return parseColorIn(raw, Color.black);
}

fn parseColorIn(raw: []const u8, current: Color) ?Color {
    return switch (css_mod.parseColor(raw) orelse return null) {
        .rgba => |c| .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a },
        .transparent => Color.transparent,
        .current_color => current,
    };
}

fn trimWs(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\n\r");
}
