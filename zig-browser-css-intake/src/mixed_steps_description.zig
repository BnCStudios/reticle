//! Complete natural contribution for the ordinary mixed Steps description.
//! Heading and direct paragraph scope are shared with the linked owner;
//! the supplied projection remains measurement, never paint or hit testing.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const common = @import("owned_steps_description.zig");
const tape = @import("measured_inline_tape.zig");
const collect = @import("mixed_collect.zig");
const plans = @import("steps_ordered_inline_plan.zig");

pub const RunProvider = struct {
    code_and_emphasis: collect.Css,
    shape: tape.Shape,
    typeface: ?plans.Reader = null,
};
pub const RecordInto = struct {
    allocator: std.mem.Allocator,
    storage: *?*const plans.Plan,
};

pub const Prepared = struct {
    ctx: *const anyopaque,
    at: *const fn (*const anyopaque, common.Winner) anyerror!RunProvider,
};
pub const Proof = struct {
    source: u16,
    paragraph: u16,
    heading: u16,
    sources: common.Sources,
    inline_size: u32,
    natural_block: u32,
    lines: tape.Result,
};
const stop = error.UnprovedMixedDescription;

pub fn query(allocator: std.mem.Allocator, doc: dom.Document, owner: common.Winner, offer: u32, resolve: common.Resolve, heading_shape: common.Shaper, content: Prepared) !Proof {
    return queryRetainingPlan(allocator, doc, owner, offer, resolve, heading_shape, content, null);
}

pub noinline fn queryRetainingPlan(allocator: std.mem.Allocator, doc: dom.Document, owner: common.Winner, offer: u32, resolve: common.Resolve, heading_shape: common.Shaper, content: Prepared, ordered: ?RecordInto) !Proof {
    if (ordered) |record| record.storage.* = null;
    const scope = try common.requireScope(doc, owner, resolve);
    const head = heading_shape.at(heading_shape.ctx, scope.heading.computed, scope.heading_text) orelse return stop;
    if (head.width == 0 or head.width > offer) return stop;
    const heading_block = try resolve.line(scope.heading.computed, head.face);
    if (heading_block == 0) return stop;
    const provider = try content.at(content.ctx, scope.paragraph);
    const origins: ?*collect.Origins = if (ordered) |record|
        if (provider.typeface != null) record.allocator.create(collect.Origins) catch null else null
    else
        null;
    defer if (origins) |book| ordered.?.allocator.destroy(book);
    const spans = try collect.collectWithOrigins(allocator, doc, scope.paragraph.node, provider.code_and_emphasis, origins);
    const body = provider.shape.at(provider.shape.ctx, .{ .source = scope.paragraph.node, .kind = .body, .bytes = "A" }, "A") orelse return stop;
    const lines = try tape.format(spans.spans[0..spans.len], offer, body, provider.shape);
    if (lines.height == 0) return stop;
    if (ordered) |record| if (origins) |book| if (provider.typeface) |face| retain: {
        const output = record.allocator.create(plans.Plan) catch break :retain;
        plans.capture(output, doc, owner.node, scope.heading.node, scope.paragraph.node, offer, &spans, book, &lines, face) catch {
            record.allocator.destroy(output);
            break :retain;
        };
        record.storage.* = output;
    };
    return .{
        .source = owner.node,
        .heading = scope.heading.node,
        .paragraph = scope.paragraph.node,
        .sources = common.sources(owner.node, &scope),
        .inline_size = offer,
        .natural_block = try std.math.add(u32, lines.height, try std.math.add(u32, heading_block, scope.margin_after)),
        .lines = lines,
    };
}

const layout = @import("layout");
const Fixture = struct {
    missing_code: bool = false,
    fn at(_: *const anyopaque, node: u16, _: css.Computed) !common.Winner {
        var s: css.Computed = .{};
        if (node == 1) s.style.margin_bottom = .{ .px = 8 };
        return .{ .node = node, .computed = s };
    }
    fn line(_: css.Computed, _: layout.FaceMetrics) !u32 {
        return 16 * 64;
    }
    fn heading(_: *const anyopaque, _: css.Computed, src: []const u8) ?common.Shaped {
        return .{ .width = @intCast(src.len * 8 * 64), .face = .{ .face_id = 1, .ascent_64 = 640, .descent_64 = 128, .normal_line_height = 16, .advances_64 = @splat(0) } };
    }
    fn run(raw: *const anyopaque, _: common.Winner) !RunProvider {
        return .{ .code_and_emphasis = .{ .ctx = raw, .code = code, .emphasis = emphasis }, .shape = .{ .ctx = raw, .at = shape } };
    }
    fn code(raw: *const anyopaque, node: u16) !collect.Source {
        const self: *const Fixture = @ptrCast(@alignCast(raw));
        if (self.missing_code) return error.UnprovedCode;
        return .{ .node = node, .before = '`', .body = "npm run", .after = '`' };
    }
    fn emphasis(_: *const anyopaque, _: u16) !void {}
    fn shape(_: *const anyopaque, _: tape.Span, src: []const u8) ?tape.Metrics {
        return .{ .width = @intCast(src.len * 8 * 64), .above = 768, .below = 256 };
    }
};
test "mixed block keeps heading gap and complete runs, or does not yield a contribution" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const doc = try dom.parse(a, "<section><h4>One title</h4><div><p>Go <code>npm run</code> <em>now please</em>.</p></div></section>", .{});
    defer doc.deinit(a);
    var f: Fixture = .{};
    const own: common.Winner = .{ .node = 0, .computed = .{} };
    const resolve: common.Resolve = .{ .ctx = &f, .at = Fixture.at, .line = Fixture.line };
    const shaper: common.Shaper = .{ .ctx = &f, .at = Fixture.heading };
    const prepare: Prepared = .{ .ctx = &f, .at = Fixture.run };
    const found = try query(arena.allocator(), doc, own, 112 * 64, resolve, shaper, prepare);
    try std.testing.expectEqual(@as(u32, 56 * 64), found.natural_block);
    try std.testing.expect(found.sources.role(doc, own.node, found.heading) == .heading);
    try std.testing.expect(found.sources.role(doc, own.node, found.sources.wrapper) == .wrapper);
    try std.testing.expect(found.sources.role(doc, found.sources.wrapper, found.paragraph) == .paragraph);
    try std.testing.expect(found.sources.role(doc, own.node, found.paragraph) == null);
    try std.testing.expectEqual(@as(usize, 2), found.lines.line_count);
    f.missing_code = true;
    try std.testing.expectError(error.UnprovedCode, query(arena.allocator(), doc, own, 112 * 64, resolve, shaper, prepare));
}

/// True static, baseline, non-replaced EM in this owned paragraph. The
/// caller supplies the same-source native winner, including whether it
/// generated content. This proves UA slant selection for natural sizing
/// only: the SVG/paint/interaction systems do not consult this helper.
pub fn permitsUaEmphasis(doc: dom.Document, paragraph: u16, owner: common.Winner, authored_inline: bool, generated: bool) bool {
    const i = owner.node;
    if (paragraph >= i or i >= doc.nodes.len or doc.nodes[paragraph].kind != .element or
        !dom.eq(doc.nodes[paragraph].value, "p") or doc.nodes[i].kind != .element or
        !dom.eq(doc.nodes[i].value, "em") or doc.nodes[i].parent != paragraph or
        generated or authored_inline or owner.computed.author_font_reset_in_chain) return false;
    const s = owner.computed.style;
    if ((s.display orelse .inline_box) != .inline_box or (s.position orelse .static) != .static or
        (s.direction orelse .ltr) != .ltr or (s.white_space orelse .normal) != .normal or
        (s.vertical_align orelse .baseline) != .baseline or (s.letter_spacing orelse 0) != 0 or
        (s.text_transform orelse .none) != .none or (s.float orelse .none) != .none or
        s.transform != null or s.translate != null or (s.border_width orelse 0) != 0 or
        !css.MarginLength.isZero(s.margin_left) or !css.MarginLength.isZero(s.margin_right)) return false;
    for ([_]?css.PaddingLength{ s.padding_left, s.padding_right, s.padding_top, s.padding_bottom }) |pad|
        if (pad != null and (pad.? != .px or pad.?.px != 0)) return false;
    if (s.borders) |bs| for (bs.edges) |edge| {
        if (edge.width != 0 and edge.style != .none and edge.style != .hidden) return false;
    };
    // Vertical margins do not alter the line box of an ordinary
    // non-replaced inline. Bound the proven input and keep it in the
    // winning style; do not substitute a margin or touch inline margins.
    for ([_]?css.MarginLength{ s.margin_top, s.margin_bottom }) |margin|
        if (margin != null and (margin.? != .px or margin.?.px < -32768 or margin.?.px > 32768)) return false;
    return true;
}

test "ordinary non-replaced EM keeps block-axis margins but refuses authored reset and inline spacing" {
    const a = std.testing.allocator;
    const doc = try dom.parse(a, "<p><em>source</em><i>other</i></p>", .{});
    defer doc.deinit(a);
    var em: common.Winner = .{ .node = 1, .computed = .{ .style = .{ .margin_top = .{ .px = 24 } } } };
    try std.testing.expect(permitsUaEmphasis(doc, 0, em, false, false));
    try std.testing.expect(!permitsUaEmphasis(doc, 0, em, true, false));
    try std.testing.expect(!permitsUaEmphasis(doc, 0, em, false, true));
    em.computed.author_font_reset_in_chain = true;
    try std.testing.expect(!permitsUaEmphasis(doc, 0, em, false, false));
    em.computed.author_font_reset_in_chain = false;
    em.computed.style.margin_left = .{ .px = 24 };
    try std.testing.expect(!permitsUaEmphasis(doc, 0, em, false, false));
    em.computed.style.margin_left = null;
    em.node = 3;
    try std.testing.expect(!permitsUaEmphasis(doc, 0, em, false, false));
}
