//! Sizing only for one closed nested preformatted panel. All in-flow
//! sources and exact token bytes are visited. The absolute control remains
//! an explicit outstanding paint/input owner, not hidden content.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");

pub const Winner = struct { node: u16, computed: css.Computed, generated: bool = false };
pub const MeasuredText = struct { width: u32, line_height: u32 };
pub const Provider = struct {
    ctx: *const anyopaque,
    winner: *const fn (*const anyopaque, u16, css.Computed) anyerror!Winner,
    /// Must accept only the normal stock mono preserving raw token boundaries
    /// for PRE text, without synthetic glyphs or fallback.
    shape: *const fn (*const anyopaque, css.Computed, []const u8) ?MeasuredText,
};
pub const Row = struct { node: u16, natural_width: u32, block_size: u32 };
pub const Result = struct {
    source: u16,
    inline_size: u32,
    header: u16,
    absolute_control: ?u16,
    pre: u16,
    code: u16,
    header_block: u32,
    block_size: u32,
    rows: [16]Row = undefined,
    count: usize = 0,
};
const stop = error.UnprovedCodePanel;
const Edges = struct {
    top: u32,
    bottom: u32,
    left: u32,
    right: u32,
    fn block(self: Edges) u32 {
        return self.top + self.bottom;
    }
    fn inlineSize(self: Edges) u32 {
        return self.left + self.right;
    }
};
fn edge(x: ?css.PaddingLength) !u32 {
    const v = x orelse return 0;
    if (v != .px or v.px > 32768) return stop;
    return v.px * 64;
}
fn padding(s: css.Style) !Edges {
    return .{ .top = try edge(s.padding_top), .bottom = try edge(s.padding_bottom), .left = try edge(s.padding_left), .right = try edge(s.padding_right) };
}
fn noMargin(s: css.Style) bool {
    return css.MarginLength.isZero(s.margin_top) and css.MarginLength.isZero(s.margin_bottom) and
        css.MarginLength.isZero(s.margin_left) and css.MarginLength.isZero(s.margin_right);
}

fn ordinary(s: css.Style, display: css.Display, white: css.WhiteSpace) bool {
    if ((s.display orelse display) != display or (s.white_space orelse .normal) != white or
        (s.direction orelse .ltr) != .ltr or
        (s.position orelse css.Position.static).outOfFlow() or (s.position orelse .static) == .sticky or
        s.width != null or s.min_width != null or s.max_width != null or s.height != null or s.max_height != null or
        s.aspect_ratio != null or
        (s.float orelse .none) != .none or (s.clear orelse .none) != .none or
        (s.letter_spacing orelse 0) != 0 or (s.text_transform orelse .none) != .none or
        (s.visibility orelse .visible) != .visible or (s.content_visibility orelse .visible) != .visible or s.hasColumns() or
        (s.container_type != null) or !std.meta.eql(s.contain orelse css.Containment{}, css.Containment{}) or
        (s.border_width orelse 0) != 0 or s.transform != null or s.translate != null or !noMargin(s))
        return false;
    if (s.borders) |b| for (b.edges) |ed| {
        if (ed.width != 0 and ed.style != .none and ed.style != .hidden) return false;
    };
    return true;
}

fn children(doc: dom.Document, parent: u16, out: []u16) !usize {
    if (parent >= doc.nodes.len) return stop;
    var n: usize = 0;
    for (doc.nodes[@as(usize, parent) + 1 ..], @as(usize, parent) + 1..) |v, i| {
        const p = v.parent orelse break;
        if (p < parent) break;
        if (p != parent) continue;
        if (n == out.len or i > std.math.maxInt(u16)) return stop;
        out[n] = @intCast(i);
        n += 1;
    }
    return n;
}
fn element(doc: dom.Document, node: u16, tag: []const u8) bool {
    return doc.nodes[node].kind == .element and dom.eq(doc.nodes[node].value, tag);
}
fn first(doc: dom.Document, parent: u16, tag: []const u8) !u16 {
    var one: [1]u16 = undefined;
    if (try children(doc, parent, &one) != 1 or !element(doc, one[0], tag)) return stop;
    return one[0];
}
fn text(doc: dom.Document, node: u16) ![]const u8 {
    var one: [1]u16 = undefined;
    if (try children(doc, node, &one) != 1 or doc.nodes[one[0]].kind != .text) return stop;
    return doc.nodes[one[0]].value;
}
fn child(p: Provider, parent: Winner, node: u16) !Winner {
    var v = try p.winner(p.ctx, node, parent.computed);
    if (v.generated or v.node != node) return stop;
    // The shared cascade tracks source white-space separately from the
    // sparse computed record. Transport the existing proven inherited
    // value only if this child has no explicit author winner.
    if (v.computed.style.white_space == null) v.computed.style.white_space = parent.computed.style.white_space;
    return v;
}
fn inside(offer: u32, edges: Edges) !u32 {
    if (edges.inlineSize() >= offer) return stop;
    return offer - edges.inlineSize();
}
fn neutral(s: css.Style, display: css.Display, white: css.WhiteSpace) !void {
    if (!ordinary(s, display, white) or s.min_height != null or
        !std.meta.eql(try padding(s), Edges{ .top = 0, .bottom = 0, .left = 0, .right = 0 }) or
        (s.overflow_x orelse .visible) != .visible or (s.overflow_y orelse .visible) != .visible)
        return stop;
}

fn coherent(a: css.Computed, b: css.Computed) bool {
    const x = a.style;
    const y = b.style;
    return a.font_px == b.font_px and (x.font_weight orelse 400) == (y.font_weight orelse 400) and
        std.meta.eql(x.font_family, y.font_family) and std.meta.eql(x.font_feature_settings, y.font_feature_settings) and
        std.meta.eql(x.line_height, y.line_height) and std.meta.eql(x.font_variant_ligatures, y.font_variant_ligatures) and
        std.meta.eql(x.font_variant_numeric, y.font_variant_numeric) and
        (y.vertical_align orelse .baseline) == .baseline and (y.font_variation_settings orelse .normal) == .normal;
}

pub fn query(doc: dom.Document, owner: Winner, offer: u32, p: Provider) !Result {
    if (owner.generated or offer == 0 or offer > 32768 * 64) return stop;
    try neutral(owner.computed.style, .block, .normal);
    const decorated = try child(p, owner, try first(doc, owner.node, "div"));
    try neutral(decorated.computed.style, .block, .normal);
    const shell = try child(p, decorated, try first(doc, decorated.node, "div"));
    const ss = shell.computed.style;
    if (!ordinary(ss, .block, .normal) or ss.min_height != null or (ss.overflow_x orelse .visible) != .visible or (ss.overflow_y orelse .visible) != .visible) return stop;
    const shell_pad = try padding(ss);
    const shell_offer = try inside(offer, shell_pad);
    var pair: [2]u16 = undefined;
    if (try children(doc, shell.node, &pair) != 2 or !element(doc, pair[0], "div") or !element(doc, pair[1], "div")) return stop;
    const header = try child(p, shell, pair[0]);
    const pre_wrap = try child(p, shell, pair[1]);
    try neutral(header.computed.style, .block, .normal);
    try neutral(pre_wrap.computed.style, .block, .normal);
    if (header.computed.style.position != .relative) return stop;

    var hdr_kids: [2]u16 = undefined;
    const hcount = try children(doc, header.node, &hdr_kids);
    if (hcount == 0 or !element(doc, hdr_kids[0], "div")) return stop;
    const title = try child(p, header, hdr_kids[0]);
    const ts = title.computed.style;
    if (!ordinary(ts, .block, .normal) or ts.min_height != null or (ts.overflow_x orelse .visible) != .visible or (ts.overflow_y orelse .visible) != .visible) return stop;
    var control: ?u16 = null;
    if (hcount == 2) {
        if (!element(doc, hdr_kids[1], "button")) return stop;
        const abs_control = try child(p, header, hdr_kids[1]);
        if (abs_control.computed.style.position != .absolute) return stop;
        control = abs_control.node;
    }
    const title_pad = try padding(ts);
    const raw_title = try text(doc, title.node);
    if (raw_title.len == 0 or raw_title.len > 64) return stop;
    for (raw_title) |c| if (!std.ascii.isAlphabetic(c)) return stop;
    const title_measure = p.shape(p.ctx, title.computed, raw_title) orelse return stop;
    if (title_measure.width == 0 or title_measure.width > try inside(shell_offer, title_pad) or title_measure.line_height == 0) return stop;
    const header_block = try std.math.add(u32, title_measure.line_height, title_pad.block());

    var pre = try child(p, pre_wrap, try first(doc, pre_wrap.node, "pre"));
    // The sparse author cascade omits PRE's UA default. An actual
    // author reset is retained, not overwritten.
    if (pre.computed.style.white_space == null) pre.computed.style.white_space = .pre;
    const ps = pre.computed.style;
    if (!ordinary(ps, .flex, .pre) or ps.min_height != null or
        (ps.overflow_x orelse .visible) != .auto or (ps.overflow_y orelse .visible) != .auto or
        (ps.flex_direction orelse .row) != .row or (ps.flex_wrap orelse .nowrap) != .nowrap or
        (ps.align_items orelse .normal) != .normal or (ps.align_content orelse .normal) != .normal or
        (ps.justify_content orelse .normal) != .normal) return stop;
    const pre_pad = try padding(ps);
    const code_offer = try inside(shell_offer, pre_pad);
    const code = try child(p, pre, try first(doc, pre.node, "code"));
    const cs = code.computed.style;
    try neutral(cs, .block, .pre);
    if (cs.flex_grow != 1 or cs.flex_shrink != 0 or (cs.flex_basis != null and cs.flex_basis.? != .auto) or !coherent(pre.computed, code.computed) or
        (cs.font_variant_ligatures orelse .normal) != .normal) return stop;

    var out: Result = .{ .source = owner.node, .inline_size = offer, .header = header.node, .absolute_control = control, .pre = pre.node, .code = code.node, .block_size = 0, .header_block = header_block };
    var lines: [16]u16 = undefined;
    const count = try children(doc, code.node, &lines);
    if (count == 0) return stop;
    var total = try std.math.add(u32, header_block, shell_pad.block() + pre_pad.block());
    for (lines[0..count], 0..) |node, i| {
        if (!element(doc, node, "span")) return stop;
        const line = try child(p, code, node);
        const ls = line.computed.style;
        if (!ordinary(ls, .block, .pre) or !coherent(code.computed, line.computed) or
            !std.meta.eql(try padding(ls), Edges{ .top = 0, .bottom = 0, .left = 0, .right = 0 }) or
            (ls.overflow_x orelse .visible) != .visible or (ls.overflow_y orelse .visible) != .visible)
            return stop;
        var tokens: [16]u16 = undefined;
        const nt = try children(doc, node, &tokens);
        if (nt == 0) return stop;
        var sentence: [256]u8 = undefined;
        var len: usize = 0;
        var segmented_advance: u32 = 0;
        var segment_line: ?u32 = null;
        for (tokens[0..nt]) |part| {
            if (!element(doc, part, "span")) return stop;
            const token = try child(p, line, part);
            try neutral(token.computed.style, .inline_box, .pre);
            if (!coherent(line.computed, token.computed)) return stop;
            const raw = try text(doc, part);
            if (raw.len == 0 or raw.len > sentence.len - len) return stop;
            for (raw) |b| if (b < ' ' or b > '~' or b == '&') return stop;
            const shaped = p.shape(p.ctx, token.computed, raw) orelse return stop;
            if (shaped.width == 0 or shaped.line_height == 0 or (segment_line != null and segment_line.? != shaped.line_height)) return stop;
            segment_line = shaped.line_height;
            segmented_advance = try std.math.add(u32, segmented_advance, shaped.width);
            @memcpy(sentence[len..][0..raw.len], raw);
            len += raw.len;
        }
        const row = p.shape(p.ctx, line.computed, sentence[0..len]) orelse return stop;
        if (row.width == 0 or segmented_advance > code_offer or row.line_height == 0 or row.line_height != segment_line) return stop;
        const minimum = if (ls.min_height) |v| b: {
            if (v != .px or v.px > 32768) return stop;
            break :b v.px * 64;
        } else 0;
        if (minimum > row.line_height or (minimum != 0 and i + 1 == count)) return stop;
        out.rows[i] = .{ .node = node, .natural_width = segmented_advance, .block_size = row.line_height };
        total = try std.math.add(u32, total, row.line_height);
    }
    out.count = count;
    out.block_size = total;
    return out;
}

const Example = struct {
    static_button: bool = false,
    reset_pre: ?css.WhiteSpace = null,
    const source = "<div><div><div><div><div>Title</div><button>Copy</button></div><div><pre><code><span><span>Hello</span><span> world</span></span><span><span>Second</span></span></code></pre></div></div></div></div>";

    fn styles(raw: *const anyopaque, node: u16, inherited: css.Computed) !Winner {
        const self: *const Example = @ptrCast(@alignCast(raw));
        var c: css.Computed = .{ .font_px = 14 };
        _ = inherited;
        switch (node) {
            1 => {},
            2 => c.style.padding_top = .{ .px = 4 },
            3 => c.style.position = .relative,
            4 => {
                c.style.padding_top = .{ .px = 2 };
                c.style.padding_bottom = .{ .px = 6 };
            },
            6 => c.style.position = if (self.static_button) .static else .absolute,
            8 => {},
            9 => {
                c.style.display = .flex;
                c.style.overflow_x = .auto;
                c.style.overflow_y = .auto;
                c.style.padding_top = .{ .px = 20 };
                c.style.padding_bottom = .{ .px = 20 };
                c.style.white_space = self.reset_pre;
            },
            10 => {
                c.style.flex_grow = 1;
                c.style.flex_shrink = 0;
            },
            11, 16 => c.style.display = .block,
            12, 14, 17 => {},
            else => return stop,
        }
        return .{ .node = node, .computed = c };
    }
    fn shape(_: *const anyopaque, _: css.Computed, raw: []const u8) ?MeasuredText {
        if (raw.len == 0) return null;
        return .{ .width = @intCast(raw.len * 64), .line_height = 1280 };
    }
};

test "entire source panel sizes real rows and reports absolute control separately" {
    const doc = try dom.parse(std.testing.allocator, Example.source, .{});
    defer doc.deinit(std.testing.allocator);
    var example: Example = .{};
    const p: Provider = .{ .ctx = &example, .winner = Example.styles, .shape = Example.shape };
    const origin: Winner = .{ .node = 0, .computed = .{} };
    const got = try query(doc, origin, 80 * 64, p);
    try std.testing.expectEqual(@as(?u16, 6), got.absolute_control);
    try std.testing.expectEqual(@as(u32, 112 * 64), got.block_size);
    try std.testing.expectEqual(@as(usize, 2), got.count);
    try std.testing.expectEqual(@as(u32, 11 * 64), got.rows[0].natural_width);
    try std.testing.expectError(stop, query(doc, origin, 9 * 64, p));
    example.static_button = true;
    try std.testing.expectError(stop, query(doc, origin, 80 * 64, p));
    example.static_button = false;
    for ([_]css.WhiteSpace{ .normal, .pre_wrap }) |unsupported| {
        example.reset_pre = unsupported;
        try std.testing.expectError(stop, query(doc, origin, 80 * 64, p));
    }
}
