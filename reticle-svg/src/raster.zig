const std = @import("std");
const svg = @import("svg.zig");
const xml = @import("xml.zig");
const path = @import("path.zig");
const transform = @import("transform.zig");
const stroke = @import("stroke.zig");
const bounds = @import("bounds.zig");
const layer = @import("layer.zig");
const fill = @import("fill.zig");
const gradient_paint = @import("gradient_paint.zig");
const Work = @import("work.zig").Work;

const Matrix = transform.Matrix;

pub const Image = struct {
    width: u32,
    height: u32,
    pixels: []u8,
    allocator: std.mem.Allocator,

    pub fn deinit(self: *Image) void {
        self.allocator.free(self.pixels);
    }

    pub fn getPixel(self: Image, x: u32, y: u32) svg.Color {
        if (x >= self.width or y >= self.height) return svg.Color.transparent;
        const idx = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return .{
            .r = self.pixels[idx],
            .g = self.pixels[idx + 1],
            .b = self.pixels[idx + 2],
            .a = self.pixels[idx + 3],
        };
    }
};

/// One `clip-path` in force, with the user space of the element that set it.
const Clip = struct {
    node_idx: usize,
    matrix: Matrix,
    /// Around that element, for a clip path in units of it.
    box: ?bounds.Box,
    outer: ?*const Clip,
};

/// What can go wrong with a shape that is worth an error.
const ShapeError = error{ PointLimitExceeded, CommandLimitExceeded, OutOfMemory };

/// The most elements looked at to find whether paints in a group can overlap.
const max_overlap_search = 64;

const RenderContext = struct {
    allocator: std.mem.Allocator,
    doc: *const svg.Document,
    limits: svg.Limits,
    viewport: svg.Size,
    pool: layer.Pool,
    filler: fill.Filler,
    /// What shapes are drawn into: the picture, an opacity layer or a clip mask.
    target: *layer.Layer,
    use_stack: std.ArrayList(usize) = .empty,
    render_ops: usize = 0,

    fn countOp(self: *RenderContext) error{RenderOpLimitExceeded}!void {
        if (self.render_ops >= self.limits.max_render_ops) return error.RenderOpLimitExceeded;
        self.render_ops += 1;
    }

    /// Attribute text is read again each time its element is drawn.
    fn chargeAttributes(self: *RenderContext, node: xml.Node) error{RenderWorkLimitExceeded}!void {
        var bytes: u64 = 0;
        for (node.attrs) |a| bytes +|= a.value.len;
        try self.pool.work.charge(bytes *| 8);
    }

    fn shape(self: *RenderContext, node: xml.Node, mat: Matrix) ShapeError!?[]path.Subpath {
        return buildShapeSubpaths(self.allocator, node, self.viewport, self.pathLimits(mat));
    }

    fn pathLimits(self: *const RenderContext, mat: Matrix) path.PathLimits {
        var out = self.limits.pathLimits();
        out.scale = mat.largestScale();
        return out;
    }

    fn deinit(self: *RenderContext) void {
        self.filler.deinit(self.allocator);
        self.use_stack.deinit(self.allocator);
    }
};

pub fn render(
    allocator: std.mem.Allocator,
    doc: *const svg.Document,
    out_width: ?u32,
    out_height: ?u32,
    limits: svg.Limits,
) svg.SvgError!Image {
    const w: u32 = out_width orelse @max(1, std.math.lossyCast(u32, @ceil(doc.width)));
    const h: u32 = out_height orelse @max(1, std.math.lossyCast(u32, @ceil(doc.height)));

    if (w == 0 or h == 0 or w > limits.max_width or h > limits.max_height) {
        return error.DimensionLimitExceeded;
    }

    const pixel_count = std.math.mul(usize, w, h) catch return error.DimensionLimitExceeded;
    if (pixel_count > limits.max_pixels) return error.DimensionLimitExceeded;
    const byte_count = std.math.mul(usize, pixel_count, 4) catch return error.DimensionLimitExceeded;
    const pixels = try allocator.alloc(u8, byte_count);
    errdefer allocator.free(pixels);
    @memset(pixels, 0);

    const image = Image{
        .width = w,
        .height = h,
        .pixels = pixels,
        .allocator = allocator,
    };

    var work: Work = .{ .left = limits.max_raster_work };
    const picture: layer.Area = .{ .x1 = w, .y1 = h };
    var base: layer.Layer = .{ .area = picture, .pixels = pixels };
    var ctx = RenderContext{
        .allocator = allocator,
        .doc = doc,
        .limits = limits,
        .viewport = doc.viewport(),
        .pool = .{ .allocator = allocator, .work = &work, .picture = picture, .pixels_left = limits.max_layer_pixels },
        .filler = .{ .coverage = try allocator.alloc(f32, w) },
        .target = &base,
    };
    defer ctx.deinit();

    const fw: f32 = @floatFromInt(w);
    const fh: f32 = @floatFromInt(h);
    const root_matrix = if (doc.view_box) |vb|
        doc.preserve_aspect_ratio.computeMatrix(vb, fw, fh)
    else
        Matrix.scale(fw / @max(1.0, doc.width), fh / @max(1.0, doc.height));

    const root_pres = svg.Presentation.inherit(.{}, doc.xml_doc.nodes[doc.root_idx]);
    if (root_pres.displayed) try renderElement(&ctx, doc.root_idx, root_matrix, &root_pres, 1.0, null, 0, 0);
    return image;
}

fn isTag(node: xml.Node, comptime names: []const []const u8) bool {
    const tag = svg.localTag(node.tag);
    inline for (names) |name| if (std.ascii.eqlIgnoreCase(tag, name)) return true;
    return false;
}

/// Elements that draw nothing where they stand.
fn isDefinition(node: xml.Node) bool {
    return isTag(node, &.{ "defs", "clipPath", "linearGradient", "radialGradient", "stop", "title", "desc", "metadata" });
}

fn isGroup(node: xml.Node) bool {
    return isTag(node, &.{ "g", "svg" });
}

/// The user space of an element. `x` and `y` of a `use` belong to it, and so to
/// its clip path.
fn userMatrix(ctx: *const RenderContext, node: xml.Node, parent: Matrix) Matrix {
    var mat = parent;
    if (node.getAttr("transform")) |t| mat = mat.multiply(Matrix.parseList(t));
    if (isTag(node, &.{"use"})) mat = mat.multiply(Matrix.translate(
        attrLength(node, "x", ctx.viewport.width),
        attrLength(node, "y", ctx.viewport.height),
    ));
    return mat;
}

/// The element a `use` refers to.
fn useTarget(ctx: *const RenderContext, node: xml.Node) ?usize {
    const href = node.getAttr("href") orelse node.getAttr("xlink:href") orelse return null;
    if (href.len < 2 or href[0] != '#') return null;
    return ctx.doc.getNodeById(href[1..]);
}

/// Follows a `use` until `ctx.use_stack.pop()`.
fn enterUse(ctx: *RenderContext, target_idx: usize) svg.SvgError!void {
    for (ctx.use_stack.items) |active| {
        if (active == target_idx) return error.UseCycleDetected;
    }
    try ctx.use_stack.append(ctx.allocator, target_idx);
}

fn renderNode(
    ctx: *RenderContext,
    node_idx: usize,
    parent_mat: Matrix,
    parent_pres: *const svg.Presentation,
    parent_opacity: f32,
    outer_clip: ?*const Clip,
    depth: usize,
    use_depth: usize,
) svg.SvgError!void {
    if (depth > ctx.limits.max_depth) return error.DepthLimitExceeded;
    if (use_depth > ctx.limits.max_use_depth) return error.UseDepthExceeded;
    try ctx.countOp();

    const node = ctx.doc.xml_doc.nodes[node_idx];
    if (isDefinition(node)) return;
    try ctx.chargeAttributes(node);
    const pres = svg.Presentation.inherit(parent_pres.*, node);
    if (!pres.displayed) return;
    try renderElement(ctx, node_idx, userMatrix(ctx, node, parent_mat), &pres, parent_opacity, outer_clip, depth + 1, use_depth);
}

/// Draws an element in its user space, through a layer where that matters.
fn renderElement(
    ctx: *RenderContext,
    node_idx: usize,
    mat: Matrix,
    pres: *const svg.Presentation,
    parent_opacity: f32,
    outer_clip: ?*const Clip,
    child_depth: usize,
    use_depth: usize,
) svg.SvgError!void {
    var own_clip: Clip = undefined;
    var clip = outer_clip;
    if (pres.clip_path) |id| if (clipNode(ctx, id)) |clip_idx| {
        var box: ?bounds.Box = null;
        if (clipsByBox(ctx.doc.xml_doc.nodes[clip_idx])) {
            box = .{};
            try measure(ctx, node_idx, .identity, mat.largestScale(), &box.?, child_depth, use_depth);
        }
        own_clip = .{ .node_idx = clip_idx, .matrix = mat, .box = box, .outer = outer_clip };
        clip = &own_clip;
    };

    const opacity = std.math.clamp(parent_opacity * pres.opacity, 0.0, 1.0);
    var searched: usize = 0;
    if (!(pres.opacity < 1.0 and opacity > 0.0 and try countPaints(ctx, node_idx, pres, &searched) > 1)) {
        // At most one paint: it takes the opacity itself.
        return renderContent(ctx, node_idx, mat, pres, opacity, clip, child_depth, use_depth);
    }

    var own: layer.Layer = .{};
    defer own.free(&ctx.pool);
    const below = ctx.target;
    {
        ctx.target = &own;
        defer ctx.target = below;
        try renderContent(ctx, node_idx, mat, pres, 1.0, null, child_depth, use_depth);
    }
    if (own.pixels.len == 0) return;
    // Once for all of it, so that paints do not add up along the edge of the clip.
    const clip_mask: ?[]u8 = if (clip) |c| try buildClipMask(ctx, c) else null;
    defer if (clip_mask) |m| ctx.allocator.free(m);
    try below.composite(&ctx.pool, &own, opacity, clip_mask);
}

fn renderContent(
    ctx: *RenderContext,
    node_idx: usize,
    mat: Matrix,
    pres: *const svg.Presentation,
    opacity: f32,
    clip: ?*const Clip,
    child_depth: usize,
    use_depth: usize,
) svg.SvgError!void {
    const node = ctx.doc.xml_doc.nodes[node_idx];
    if (isGroup(node)) {
        var child_opt = node.first_child;
        while (child_opt) |cidx| : (child_opt = ctx.doc.xml_doc.nodes[cidx].next_sibling) {
            try renderNode(ctx, cidx, mat, pres, opacity, clip, child_depth, use_depth);
        }
        return;
    }
    if (isTag(node, &.{"use"})) {
        const target_idx = useTarget(ctx, node) orelse return;
        try enterUse(ctx, target_idx);
        defer _ = ctx.use_stack.pop();
        return renderNode(ctx, target_idx, mat, pres, opacity, clip, child_depth, use_depth + 1);
    }
    if (!pres.visible) return;

    const subpaths = (try ctx.shape(node, mat)) orelse return;
    defer path.freeSubpaths(ctx.allocator, subpaths);
    if (subpaths.len == 0) return;

    const clip_mask: ?[]u8 = if (clip) |c| try buildClipMask(ctx, c) else null;
    defer if (clip_mask) |m| ctx.allocator.free(m);

    var box: bounds.Box = .{};
    box.add(subpaths, .identity);

    if (fills(pres) and opacity > 0.0) {
        try paintSubpaths(ctx, subpaths, mat, pres.fill_rule, pres.fill, opacity * pres.fill_opacity, box, clip_mask);
    }
    if (strokes(pres) and opacity > 0.0) {
        const dashes = pres.stroke_dasharray.resolve(ctx.viewport.diagonal());
        const stroked = try stroke.expandStroke(ctx.allocator, subpaths, pres, dashes, ctx.pathLimits(mat), ctx.pool.work);
        defer path.freeSubpaths(ctx.allocator, stroked);
        try paintSubpaths(ctx, stroked, mat, .nonzero, pres.stroke, opacity * pres.stroke_opacity, box, clip_mask);
    }
}

fn fills(pres: *const svg.Presentation) bool {
    return pres.fill != .none and pres.fill_opacity > 0.0;
}

fn strokes(pres: *const svg.Presentation) bool {
    return pres.stroke != .none and pres.stroke_width > 0.0 and pres.stroke_opacity > 0.0;
}

/// How often the content of an element is painted: none, one or two for more.
/// What is translucent as a whole counts once. A long search ends in two.
fn countPaints(
    ctx: *RenderContext,
    node_idx: usize,
    pres: *const svg.Presentation,
    searched: *usize,
) error{RenderWorkLimitExceeded}!usize {
    const node = ctx.doc.xml_doc.nodes[node_idx];
    var next: ?usize = undefined;
    const is_use = isTag(node, &.{"use"});
    if (isGroup(node)) {
        next = node.first_child;
    } else if (is_use) {
        next = useTarget(ctx, node);
    } else {
        if (!pres.visible) return 0;
        return @as(usize, @intFromBool(fills(pres))) + @intFromBool(strokes(pres));
    }

    var count: usize = 0;
    while (next) |idx| {
        if (searched.* >= max_overlap_search) return 2;
        searched.* += 1;
        const child = ctx.doc.xml_doc.nodes[idx];
        next = if (is_use) null else child.next_sibling;
        if (isDefinition(child)) continue;
        try ctx.chargeAttributes(child);
        const child_pres = svg.Presentation.inherit(pres.*, child);
        if (!child_pres.displayed or child_pres.opacity <= 0.0) continue;
        const inner = try countPaints(ctx, idx, &child_pres, searched);
        count += if (child_pres.opacity < 1.0) @min(inner, 1) else inner;
        if (count > 1) return 2;
    }
    return count;
}

/// Adds the shapes of an element to `box`, whether they are painted or not.
/// `mat` leads from its user space to that of the box, which has `scale` pixels
/// in a unit.
fn measure(
    ctx: *RenderContext,
    node_idx: usize,
    mat: Matrix,
    scale: f32,
    box: *bounds.Box,
    child_depth: usize,
    use_depth: usize,
) svg.SvgError!void {
    const node = ctx.doc.xml_doc.nodes[node_idx];
    if (isGroup(node)) {
        var child_opt = node.first_child;
        while (child_opt) |cidx| : (child_opt = ctx.doc.xml_doc.nodes[cidx].next_sibling) {
            try measureNode(ctx, cidx, mat, scale, box, child_depth, use_depth);
        }
        return;
    }
    if (isTag(node, &.{"use"})) {
        const target_idx = useTarget(ctx, node) orelse return;
        try enterUse(ctx, target_idx);
        defer _ = ctx.use_stack.pop();
        return measureNode(ctx, target_idx, mat, scale, box, child_depth, use_depth + 1);
    }
    var plimits = ctx.pathLimits(mat);
    plimits.scale *= scale;
    const subpaths = (try buildShapeSubpaths(ctx.allocator, node, ctx.viewport, plimits)) orelse return;
    defer path.freeSubpaths(ctx.allocator, subpaths);
    box.add(subpaths, mat);
}

fn measureNode(
    ctx: *RenderContext,
    node_idx: usize,
    parent: Matrix,
    scale: f32,
    box: *bounds.Box,
    depth: usize,
    use_depth: usize,
) svg.SvgError!void {
    if (depth > ctx.limits.max_depth) return error.DepthLimitExceeded;
    if (use_depth > ctx.limits.max_use_depth) return error.UseDepthExceeded;
    try ctx.countOp();
    const node = ctx.doc.xml_doc.nodes[node_idx];
    if (isDefinition(node)) return;
    try ctx.chargeAttributes(node);
    if (!svg.Presentation.inherit(.{}, node).displayed) return;
    try measure(ctx, node_idx, userMatrix(ctx, node, parent), scale, box, depth + 1, use_depth);
}

fn paintSubpaths(
    ctx: *RenderContext,
    subpaths: []const path.Subpath,
    mat: Matrix,
    fill_rule: svg.FillRule,
    paint: svg.Paint,
    opacity: f32,
    box: bounds.Box,
    clip_mask: ?[]const u8,
) svg.SvgError!void {
    const source: fill.Source = switch (paint) {
        .none => return,
        .color => |c| .{ .color = c },
        .url => |id| blk: {
            const gradient = ctx.doc.getGradient(id) orelse return;
            break :blk .{ .gradient = gradient_paint.Sampler.init(&gradient, ctx.viewport, mat.inverse(), box) orelse return };
        },
    };
    try ctx.filler.fill(&ctx.pool, ctx.target, subpaths, mat, fill_rule, source, opacity, clip_mask);
}

/// The outline of a shape element, or null for anything else. Data that cannot be
/// read draws nothing; data over a limit is an error.
fn buildShapeSubpaths(
    allocator: std.mem.Allocator,
    node: xml.Node,
    viewport: svg.Size,
    plimits: path.PathLimits,
) ShapeError!?[]path.Subpath {
    return shapeSubpaths(allocator, node, viewport, plimits) catch |err| switch (err) {
        error.InvalidPath => null,
        error.PointLimitExceeded => {
            // What fits at its own size is not refused for being enlarged.
            if (plimits.coarse or plimits.fineness() == 1.0) return error.PointLimitExceeded;
            var coarse = plimits;
            coarse.coarse = true;
            return buildShapeSubpaths(allocator, node, viewport, coarse);
        },
        error.CommandLimitExceeded, error.OutOfMemory => |e| e,
    };
}

fn shapeSubpaths(
    allocator: std.mem.Allocator,
    node: xml.Node,
    viewport: svg.Size,
    plimits: path.PathLimits,
) path.PathError!?[]path.Subpath {
    const tag = svg.localTag(node.tag);
    const w = viewport.width;
    const h = viewport.height;
    if (std.ascii.eqlIgnoreCase(tag, "path")) {
        const d = node.getAttr("d") orelse return null;
        return try path.parsePathData(allocator, d, plimits);
    }
    if (std.ascii.eqlIgnoreCase(tag, "rect")) {
        return try path.buildRect(
            allocator,
            attrLength(node, "x", w),
            attrLength(node, "y", h),
            attrLength(node, "width", w),
            attrLength(node, "height", h),
            attrLength(node, "rx", w),
            attrLength(node, "ry", h),
            plimits,
        );
    }
    if (std.ascii.eqlIgnoreCase(tag, "circle")) {
        const cx = attrLength(node, "cx", w);
        const cy = attrLength(node, "cy", h);
        const r = attrLength(node, "r", viewport.diagonal());
        return try path.buildEllipse(allocator, cx, cy, r, r, plimits);
    }
    if (std.ascii.eqlIgnoreCase(tag, "ellipse")) {
        return try path.buildEllipse(
            allocator,
            attrLength(node, "cx", w),
            attrLength(node, "cy", h),
            attrLength(node, "rx", w),
            attrLength(node, "ry", h),
            plimits,
        );
    }
    if (std.ascii.eqlIgnoreCase(tag, "line")) {
        return try path.buildLine(
            allocator,
            attrLength(node, "x1", w),
            attrLength(node, "y1", h),
            attrLength(node, "x2", w),
            attrLength(node, "y2", h),
            plimits,
        );
    }
    if (std.ascii.eqlIgnoreCase(tag, "polyline")) {
        const pts = node.getAttr("points") orelse return null;
        return try path.buildPoly(allocator, pts, false, plimits);
    }
    if (std.ascii.eqlIgnoreCase(tag, "polygon")) {
        const pts = node.getAttr("points") orelse return null;
        return try path.buildPoly(allocator, pts, true, plimits);
    }
    return null;
}

/// The clip path with this id, if there is one.
fn clipNode(ctx: *const RenderContext, id: []const u8) ?usize {
    const idx = ctx.doc.getNodeById(id) orelse return null;
    return if (isTag(ctx.doc.xml_doc.nodes[idx], &.{"clipPath"})) idx else null;
}

/// Whether a clip path is written in units of the element that it clips.
fn clipsByBox(node: xml.Node) bool {
    return std.ascii.eqlIgnoreCase(node.getAttr("clipPathUnits") orelse "", "objectBoundingBox");
}

/// Whether the children of an element are visible unless they say otherwise.
fn inheritedVisibility(ctx: *RenderContext, node_idx: usize) error{RenderWorkLimitExceeded}!bool {
    var next: ?usize = node_idx;
    while (next) |idx| {
        const node = ctx.doc.xml_doc.nodes[idx];
        try ctx.chargeAttributes(node);
        if (svg.ownVisibility(node)) |visible| return visible;
        next = node.parent;
    }
    return true;
}

/// The coverage left by every clip path in the chain.
fn buildClipMask(ctx: *RenderContext, clip: *const Clip) svg.SvgError![]u8 {
    const mask = try buildOneClipMask(ctx, clip);
    errdefer ctx.allocator.free(mask);

    var link = clip.outer;
    while (link) |c| : (link = c.outer) {
        const next = try buildOneClipMask(ctx, c);
        defer ctx.allocator.free(next);
        for (mask, next) |*kept, value| {
            kept.* = @intCast((@as(u16, kept.*) * value + 127) / 255);
        }
    }
    return mask;
}

fn buildOneClipMask(ctx: *RenderContext, clip: *const Clip) svg.SvgError![]u8 {
    const clip_node = ctx.doc.xml_doc.nodes[clip.node_idx];
    const area = ctx.pool.picture;
    const count = area.width() * area.height();
    try ctx.pool.work.charge(count);
    const mask = try ctx.allocator.alloc(u8, count);
    errdefer ctx.allocator.free(mask);
    @memset(mask, 0);

    try ctx.chargeAttributes(clip_node);
    var clip_mat = clip.matrix;
    if (clip_node.getAttr("transform")) |t| clip_mat = clip_mat.multiply(Matrix.parseList(t));
    // An element without area has no units, and nothing of it is left.
    if (clip.box) |box| clip_mat = clip_mat.multiply(box.fromUnit() orelse return mask);

    const pixels = try ctx.allocator.alloc(u8, count * 4);
    defer ctx.allocator.free(pixels);
    @memset(pixels, 0);
    var drawn: layer.Layer = .{ .area = area, .pixels = pixels };

    const inherited: svg.Presentation = .{ .visible = try inheritedVisibility(ctx, clip.node_idx) };
    var child_opt = clip_node.first_child;
    while (child_opt) |cidx| : (child_opt = ctx.doc.xml_doc.nodes[cidx].next_sibling) {
        try ctx.countOp();
        const child = ctx.doc.xml_doc.nodes[cidx];
        try ctx.chargeAttributes(child);
        const pres = svg.Presentation.inherit(inherited, child);
        if (!pres.displayed or !pres.visible) continue;
        const mat = userMatrix(ctx, child, clip_mat);
        const subpaths = (try ctx.shape(child, mat)) orelse continue;
        defer path.freeSubpaths(ctx.allocator, subpaths);
        try ctx.filler.fill(&ctx.pool, &drawn, subpaths, mat, .nonzero, .{ .color = .white }, 1.0, null);
    }

    for (mask, 0..) |*coverage, i| coverage.* = pixels[i * 4 + 3];
    return mask;
}

/// A geometry attribute, zero when absent; `%` is a share of `reference`.
fn attrLength(node: xml.Node, name: []const u8, reference: f32) f32 {
    const raw = node.getAttr(name) orelse return 0.0;
    return svg.parseLengthOf(raw, reference) orelse 0.0;
}
