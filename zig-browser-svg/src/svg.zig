const std = @import("std");
const xml = @import("xml.zig");
const path = @import("path.zig");
const transform = @import("transform.zig");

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
    max_dash_len: usize = 16,
    max_render_ops: usize = 4_096,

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

pub const DashArray = struct {
    values: [16]f32 = @splat(0.0),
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

    pub fn inherit(parent: Presentation, node: xml.Node) Presentation {
        var p = parent;
        // Group opacity multiplies at draw time rather than cascading as an inherited attribute.
        p.opacity = 1.0;
        p.clip_path = null;

        for (node.attrs) |a| {
            p.applyAttr(a.name, a.value);
        }
        if (node.getAttr("style")) |style_str| {
            p.applyStyle(style_str);
        }
        return p;
    }

    pub fn applyStyle(self: *Presentation, style_str: []const u8) void {
        var it = std.mem.splitScalar(u8, style_str, ';');
        while (it.next()) |decl| {
            const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
            const name = trimWs(decl[0..colon]);
            const val = trimWs(decl[colon + 1 ..]);
            if (name.len > 0 and val.len > 0) {
                self.applyAttr(name, val);
            }
        }
    }

    pub fn applyAttr(self: *Presentation, name: []const u8, raw: []const u8) void {
        const val = trimWs(raw);
        if (std.ascii.eqlIgnoreCase(name, "color")) {
            if (parseColor(val)) |c| self.color = c;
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
            } else {
                var i: usize = 0;
                var len: usize = 0;
                while (len < self.stroke_dasharray.values.len) {
                    const num = path.readFloat(val, &i) orelse break;
                    if (num >= 0.0 and std.math.isFinite(num)) {
                        self.stroke_dasharray.values[len] = num;
                        len += 1;
                    }
                }
                self.stroke_dasharray.len = len;
            }
        } else if (std.ascii.eqlIgnoreCase(name, "stroke-dashoffset")) {
            if (parseLength(val)) |v| {
                if (std.math.isFinite(v)) self.stroke_dasharray.offset = v;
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
    x1: f32 = 0.0,
    y1: f32 = 0.0,
    x2: f32 = 1.0,
    y2: f32 = 0.0,
    cx: f32 = 0.5,
    cy: f32 = 0.5,
    r: f32 = 0.5,
    fx: f32 = 0.5,
    fy: f32 = 0.5,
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
    if (width > @as(f32, @floatFromInt(limits.max_width)) or
        height > @as(f32, @floatFromInt(limits.max_height)))
    {
        return error.DimensionLimitExceeded;
    }

    var gradients: std.StringHashMapUnmanaged(Gradient) = .{};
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

        const g = try parseGradient(aa, &xml_doc, &id_map, node, kind.?, limits);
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

fn parseGradient(
    aa: std.mem.Allocator,
    xml_doc: *const xml.Document,
    id_map: *const std.StringHashMapUnmanaged(usize),
    node: xml.Node,
    kind: GradientKind,
    limits: Limits,
) !Gradient {
    var g = Gradient{ .kind = kind };

    // Resolve optional href/xlink:href parent gradient once (bounded depth 8).
    var base_node: ?xml.Node = null;
    if (node.getAttr("href") orelse node.getAttr("xlink:href")) |href| {
        if (href.len > 1 and href[0] == '#') {
            if (id_map.get(href[1..])) |ref_idx| {
                base_node = xml_doc.nodes[ref_idx];
            }
        }
    }

    if (base_node) |bn| {
        applyGradientAttrs(&g, bn);
    }
    applyGradientAttrs(&g, node);

    var stops: std.ArrayList(GradientStop) = .empty;
    try collectStops(aa, xml_doc, node, &stops, limits.max_stops);
    if (stops.items.len == 0) {
        if (base_node) |bn| {
            try collectStops(aa, xml_doc, bn, &stops, limits.max_stops);
        }
    }

    // Sort stops by offset (insertion sort for small bounded slice).
    if (stops.items.len > 1) {
        var i: usize = 1;
        while (i < stops.items.len) : (i += 1) {
            const key = stops.items[i];
            var j = i;
            while (j > 0 and stops.items[j - 1].offset > key.offset) : (j -= 1) {
                stops.items[j] = stops.items[j - 1];
            }
            stops.items[j] = key;
        }
    }

    g.stops = try stops.toOwnedSlice(aa);
    return g;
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
        if (node.getAttr("x1")) |s| if (parseCoordOrPercent(s)) |v| {
            g.x1 = v;
        };
        if (node.getAttr("y1")) |s| if (parseCoordOrPercent(s)) |v| {
            g.y1 = v;
        };
        if (node.getAttr("x2")) |s| if (parseCoordOrPercent(s)) |v| {
            g.x2 = v;
        };
        if (node.getAttr("y2")) |s| if (parseCoordOrPercent(s)) |v| {
            g.y2 = v;
        };
    } else {
        var saw_fx = false;
        var saw_fy = false;
        if (node.getAttr("cx")) |s| if (parseCoordOrPercent(s)) |v| {
            g.cx = v;
        };
        if (node.getAttr("cy")) |s| if (parseCoordOrPercent(s)) |v| {
            g.cy = v;
        };
        if (node.getAttr("r")) |s| if (parseCoordOrPercent(s)) |v| {
            g.r = @max(0.0, v);
        };
        if (node.getAttr("fx")) |s| if (parseCoordOrPercent(s)) |v| {
            g.fx = v;
            saw_fx = true;
        };
        if (node.getAttr("fy")) |s| if (parseCoordOrPercent(s)) |v| {
            g.fy = v;
            saw_fy = true;
        };
        if (!saw_fx) g.fx = g.cx;
        if (!saw_fy) g.fy = g.cy;
    }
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

fn rootLength(raw: ?[]const u8) SvgError!?f32 {
    const s = trimWs(raw orelse return null);
    if (std.mem.endsWith(u8, s, "%")) return null;
    const v = parseLength(s) orelse return null;
    return if (std.math.isFinite(v) and v > 0) v else error.DimensionLimitExceeded;
}

pub fn parseLength(raw: []const u8) ?f32 {
    const s = trimWs(raw);
    if (s.len == 0) return null;
    var i: usize = 0;
    const val = path.readFloat(s, &i) orelse return null;
    const unit = trimWs(s[i..]);
    if (unit.len == 0 or std.ascii.eqlIgnoreCase(unit, "px")) return val;
    if (std.ascii.eqlIgnoreCase(unit, "pt")) return val * (96.0 / 72.0);
    if (std.ascii.eqlIgnoreCase(unit, "pc")) return val * 16.0;
    if (std.ascii.eqlIgnoreCase(unit, "in")) return val * 96.0;
    if (std.ascii.eqlIgnoreCase(unit, "cm")) return val * (96.0 / 2.54);
    if (std.ascii.eqlIgnoreCase(unit, "mm")) return val * (96.0 / 25.4);
    if (std.mem.eql(u8, unit, "%")) return val * 0.01;
    return val;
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

pub fn parseColor(raw: []const u8) ?Color {
    const s = trimWs(raw);
    if (s.len == 0) return null;

    if (s[0] == '#') {
        const hex = s[1..];
        if (hex.len == 3) {
            const r = hexNibble(hex[0]) orelse return null;
            const g = hexNibble(hex[1]) orelse return null;
            const b = hexNibble(hex[2]) orelse return null;
            return .{ .r = r * 17, .g = g * 17, .b = b * 17, .a = 255 };
        } else if (hex.len == 4) {
            const r = hexNibble(hex[0]) orelse return null;
            const g = hexNibble(hex[1]) orelse return null;
            const b = hexNibble(hex[2]) orelse return null;
            const a = hexNibble(hex[3]) orelse return null;
            return .{ .r = r * 17, .g = g * 17, .b = b * 17, .a = a * 17 };
        } else if (hex.len == 6) {
            const r = hexByte(hex[0..2]) orelse return null;
            const g = hexByte(hex[2..4]) orelse return null;
            const b = hexByte(hex[4..6]) orelse return null;
            return .{ .r = r, .g = g, .b = b, .a = 255 };
        } else if (hex.len == 8) {
            const r = hexByte(hex[0..2]) orelse return null;
            const g = hexByte(hex[2..4]) orelse return null;
            const b = hexByte(hex[4..6]) orelse return null;
            const a = hexByte(hex[6..8]) orelse return null;
            return .{ .r = r, .g = g, .b = b, .a = a };
        }
        return null;
    }

    if (std.ascii.startsWithIgnoreCase(s, "rgb(") or std.ascii.startsWithIgnoreCase(s, "rgba(")) {
        const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
        const close = std.mem.lastIndexOfScalar(u8, s, ')') orelse return null;
        if (close <= open) return null;
        const inner = s[open + 1 .. close];
        var i: usize = 0;
        const r = readRgbChannel(inner, &i) orelse return null;
        const g = readRgbChannel(inner, &i) orelse return null;
        const b = readRgbChannel(inner, &i) orelse return null;
        var a: u8 = 255;
        if (path.readFloat(inner, &i)) |af| {
            a = @intFromFloat(std.math.round(std.math.clamp(af, 0.0, 1.0) * 255.0));
        }
        return .{ .r = r, .g = g, .b = b, .a = a };
    }

    return parseNamedColor(s);
}

fn readRgbChannel(s: []const u8, i: *usize) ?u8 {
    const val = path.readFloat(s, i) orelse return null;
    if (i.* < s.len and s[i.*] == '%') {
        i.* += 1;
        return @intFromFloat(std.math.round(std.math.clamp(val, 0.0, 100.0) * 2.55));
    }
    return @intFromFloat(std.math.round(std.math.clamp(val, 0.0, 255.0)));
}

fn hexNibble(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    if (c >= 'A' and c <= 'F') return c - 'A' + 10;
    return null;
}

fn hexByte(s: []const u8) ?u8 {
    const hi = hexNibble(s[0]) orelse return null;
    const lo = hexNibble(s[1]) orelse return null;
    return (hi << 4) | lo;
}

fn parseNamedColor(name: []const u8) ?Color {
    const Entry = struct { []const u8, u8, u8, u8, u8 };
    const table = [_]Entry{
        .{ "transparent", 0, 0, 0, 0 },
        .{ "black", 0, 0, 0, 255 },
        .{ "white", 255, 255, 255, 255 },
        .{ "red", 255, 0, 0, 255 },
        .{ "green", 0, 128, 0, 255 },
        .{ "lime", 0, 255, 0, 255 },
        .{ "blue", 0, 0, 255, 255 },
        .{ "yellow", 255, 255, 0, 255 },
        .{ "cyan", 0, 255, 255, 255 },
        .{ "aqua", 0, 255, 255, 255 },
        .{ "magenta", 255, 0, 255, 255 },
        .{ "fuchsia", 255, 0, 255, 255 },
        .{ "gray", 128, 128, 128, 255 },
        .{ "grey", 128, 128, 128, 255 },
        .{ "silver", 192, 192, 192, 255 },
        .{ "maroon", 128, 0, 0, 255 },
        .{ "olive", 128, 128, 0, 255 },
        .{ "purple", 128, 0, 128, 255 },
        .{ "teal", 0, 128, 128, 255 },
        .{ "navy", 0, 0, 128, 255 },
        .{ "orange", 255, 165, 0, 255 },
        .{ "pink", 255, 192, 203, 255 },
        .{ "brown", 165, 42, 42, 255 },
        .{ "gold", 255, 215, 0, 255 },
        .{ "indigo", 75, 0, 130, 255 },
        .{ "violet", 238, 130, 238, 255 },
        .{ "coral", 255, 127, 80, 255 },
        .{ "tomato", 255, 99, 71, 255 },
        .{ "steelblue", 70, 130, 180, 255 },
        .{ "slategray", 112, 128, 144, 255 },
        .{ "darkgray", 169, 169, 169, 255 },
        .{ "lightgray", 211, 211, 211, 255 },
    };
    for (table) |e| {
        if (std.ascii.eqlIgnoreCase(name, e[0])) {
            return .{ .r = e[1], .g = e[2], .b = e[3], .a = e[4] };
        }
    }
    return null;
}

fn trimWs(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\n\r");
}
