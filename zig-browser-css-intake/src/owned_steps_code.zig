//! Sizing only for one closed nested preformatted panel. All in-flow
//! sources and exact token bytes are visited. The absolute control remains
//! an explicit outstanding paint/input owner, not hidden content.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const geom = @import("step_code_track.zig");
const rows = @import("owned_code_rows.zig");
const own_copy = @import("owned_steps_copy_material.zig");

pub const Winner = struct {
    node: u16,
    computed: css.Computed,
    generated: bool = false,
    wide: ?css.Program.WideBlockInk = null,
};
pub const MeasuredText = struct { width: u32, line_height: u32 };
pub const Progress = struct {
    pub const Stage = enum { owner, decorated, shell, header, title_cascade, control_cascade, title_shape, pre_cascade, code_cascade, copy_material, row_cascade, tokens_and_scroll };
    source: u16,
    stage: Stage = .owner,
};

fn reached(p: Provider, source: u16, stage: Progress.Stage) u16 {
    if (p.progress) |trace| trace.* = .{ .source = source, .stage = stage };
    return source;
}

pub const Provider = struct {
    progress: ?*Progress = null,
    ctx: *const anyopaque,
    winner: *const fn (*const anyopaque, u16, css.Computed) anyerror!Winner,
    row_winner: ?*const fn (*const anyopaque, u16, css.Computed) anyerror!Winner = null,
    active_copy: ?*const fn (*const anyopaque, dom.Document, *const Winner, *const Winner, geom.Rect) anyerror!own_copy.Source = null,
    /// Must accept only the normal stock mono preserving raw token boundaries
    /// for PRE text, without synthetic glyphs or fallback.
    shape: *const fn (*const anyopaque, css.Computed, []const u8) ?MeasuredText,
    /// HTML entity decoding only, preserving preformatted spaces and
    /// token origin. No percent decoding, folding or reference substitution.
    decode_ascii: ?*const fn (*const anyopaque, []const u8, []u8) ?[]const u8 = null,
};
pub const Row = struct {
    node: u16,
    natural_width: u32,
    block_size: u32,
    paint: rows.Ink = .ordinary,
    position: ?geom.Placed = null,
    clip: ?geom.Rect = null,
};

pub const Result = struct {
    source: u16,
    inline_size: u32,
    header: u16,
    absolute_control: ?u16,
    copy_material: ?own_copy.Source = null,
    pre: u16,
    code: u16,
    shell: u16 = 0,
    header_block: u32,
    block_size: u32,
    rows: [16]Row = undefined,
    count: usize = 0,
    scroll: ?geom.Result = null,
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
    return childWith(p, parent, node, p.winner, false);
}
fn childWith(p: Provider, parent: Winner, node: u16, winner: @FieldType(Provider, "winner"), allow_wide: bool) !Winner {
    var v = try winner(p.ctx, node, parent.computed);
    if (!allow_wide and v.wide != null) return stop;
    if (v.generated or v.node != node or (v.wide != null) != (v.computed.wide_color_omissions != 0)) return stop;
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
    var out: Result = undefined;
    try queryInto(doc, owner, offer, p, .fitted, &out);
    return out;
}

/// Only for a caller that already proved the normal stock overlay-scrollbar
/// profile. This does not create scroll state or authority for unknown
/// environments, and its clips are not publication by themselves.
pub fn queryWithOverlayScrollbar(doc: dom.Document, owner: Winner, offer: u32, p: Provider) !Result {
    var out: Result = undefined;
    try queryWithOverlayScrollbarInto(doc, owner, offer, p, &out);
    return out;
}
const ScrollProfile = enum { fitted, stock_overlay };

pub fn queryWithOverlayScrollbarInto(doc: dom.Document, owner: Winner, offer: u32, p: Provider, out: *Result) !void {
    return queryInto(doc, owner, offer, p, .stock_overlay, out);
}
noinline fn queryInto(doc: dom.Document, owner: Winner, offer: u32, p: Provider, profile: ScrollProfile, out: *Result) !void {
    if (owner.generated or owner.wide != null or offer == 0 or offer > 32768 * 64) return stop;
    try neutral(owner.computed.style, .block, .normal);
    const decorated = try child(p, owner, reached(p, try first(doc, owner.node, "div"), .decorated));
    try neutral(decorated.computed.style, .block, .normal);
    const shell = try child(p, decorated, reached(p, try first(doc, decorated.node, "div"), .shell));
    if (decorated.wide != null or shell.wide != null) return stop;
    const ss = shell.computed.style;
    if (!ordinary(ss, .block, .normal) or ss.min_height != null or (ss.overflow_x orelse .visible) != .visible or (ss.overflow_y orelse .visible) != .visible) return stop;
    const shell_pad = try padding(ss);
    const shell_offer = try inside(offer, shell_pad);
    var pair: [2]u16 = undefined;
    if (try children(doc, shell.node, &pair) != 2 or !element(doc, pair[0], "div") or !element(doc, pair[1], "div")) return stop;
    const header = try child(p, shell, reached(p, pair[0], .header));
    const pre_wrap = try child(p, shell, pair[1]);
    try neutral(header.computed.style, .block, .normal);
    try neutral(pre_wrap.computed.style, .block, .normal);
    if (header.computed.style.position != .relative) return stop;

    var hdr_kids: [2]u16 = undefined;
    const hcount = try children(doc, header.node, &hdr_kids);
    if (hcount == 0 or !element(doc, hdr_kids[0], "div")) return stop;
    const title = try child(p, header, reached(p, hdr_kids[0], .title_cascade));
    const ts = title.computed.style;
    if (!ordinary(ts, .block, .normal) or ts.min_height != null or (ts.overflow_x orelse .visible) != .visible or (ts.overflow_y orelse .visible) != .visible) return stop;
    var control: ?Winner = null;
    if (hcount == 2) {
        if (!element(doc, hdr_kids[1], "button")) return stop;
        const abs_control = try child(p, header, reached(p, hdr_kids[1], .control_cascade));
        if (abs_control.computed.style.position != .absolute) return stop;
        control = abs_control;
    }
    _ = reached(p, title.node, .title_shape);
    const title_pad = try padding(ts);
    const raw_title = try text(doc, title.node);
    if (raw_title.len == 0 or raw_title.len > 64) return stop;
    for (raw_title, 0..) |c, i| {
        if (std.ascii.isAlphabetic(c)) continue;
        if (profile != .stock_overlay or c != '.' or i == 0 or i + 1 == raw_title.len or
            !std.ascii.isAlphabetic(raw_title[i - 1]) or !std.ascii.isAlphabetic(raw_title[i + 1])) return stop;
    }
    const title_measure = p.shape(p.ctx, title.computed, raw_title) orelse return stop;
    if (title_measure.width == 0 or title_measure.width > try inside(shell_offer, title_pad) or title_measure.line_height == 0) return stop;
    const header_block = try std.math.add(u32, title_measure.line_height, title_pad.block());

    var pre = try child(p, pre_wrap, reached(p, try first(doc, pre_wrap.node, "pre"), .pre_cascade));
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
    const code = try child(p, pre, reached(p, try first(doc, pre.node, "code"), .code_cascade));
    const cs = code.computed.style;
    try neutral(cs, .block, .pre);
    if (cs.flex_grow != 1 or cs.flex_shrink != 0 or (cs.flex_basis != null and cs.flex_basis.? != .auto) or !coherent(pre.computed, code.computed) or
        (cs.font_variant_ligatures orelse .normal) != .normal) return stop;

    out.source = owner.node;
    out.inline_size = offer;
    out.header = header.node;
    out.absolute_control = if (control) |*child_control| child_control.node else null;
    out.copy_material = if (p.active_copy) |attach| capture: {
        const actual = if (control) |*element_control| element_control else return stop;
        _ = reached(p, actual.node, .copy_material);
        break :capture try attach(p.ctx, doc, &header, actual, .{
            .x = shell_pad.left,
            .y = shell_pad.top,
            .w = shell_offer,
            .h = header_block,
        });
    } else null;
    out.pre = pre.node;
    out.code = code.node;
    out.shell = shell.node;
    out.block_size = 0;
    out.header_block = header_block;
    out.count = 0;
    out.scroll = null;
    var lines: [16]u16 = undefined;
    const count = try children(doc, code.node, &lines);
    if (count == 0) return stop;
    var total = try std.math.add(u32, header_block, shell_pad.block() + pre_pad.block());
    var contracts: [16]rows.Line = undefined;
    var token_rows: [16][16]geom.Token = undefined;
    var complete: [16][256]u8 = undefined;
    var common_strut: ?u32 = null;
    for (lines[0..count], 0..) |node, i| {
        _ = reached(p, node, .row_cascade);
        if (!element(doc, node, "span")) return stop;
        const line = if (profile == .stock_overlay and p.row_winner != null)
            try childWith(p, code, node, p.row_winner.?, true)
        else
            try child(p, code, node);
        const ls = line.computed.style;
        if (!coherent(code.computed, line.computed) or (line.wide != null and profile == .fitted)) return stop;
        if (profile == .fitted and (!ordinary(ls, .block, .pre) or
            !std.meta.eql(try padding(ls), Edges{ .top = 0, .bottom = 0, .left = 0, .right = 0 }) or
            (ls.overflow_x orelse .visible) != .visible or (ls.overflow_y orelse .visible) != .visible))
            return stop;
        _ = reached(p, node, .tokens_and_scroll);
        var tokens: [16]u16 = undefined;
        const nt = try children(doc, node, &tokens);
        if (nt == 0 and profile == .fitted) return stop;
        var len: usize = 0;
        var segmented_advance: u32 = 0;
        var segment_line: ?u32 = null;
        for (tokens[0..nt], 0..) |part, k| {
            if (!element(doc, part, "span")) return stop;
            const token = try child(p, line, part);
            if (token.wide != null) return stop;
            try neutral(token.computed.style, .inline_box, .pre);
            if (!coherent(line.computed, token.computed)) return stop;
            const raw = try text(doc, part);
            if (raw.len == 0) return stop;
            var decoded: [256]u8 = undefined;
            const bytes = if (std.mem.indexOfScalar(u8, raw, '&') != null) chosen: {
                if (profile == .fitted) return stop;
                const cb = p.decode_ascii orelse return stop;
                break :chosen cb(p.ctx, raw, &decoded) orelse return stop;
            } else raw;
            if (bytes.len == 0 or bytes.len > complete[i].len - len) return stop;
            for (bytes) |b| if (b < ' ' or b > '~') return stop;
            const shaped = p.shape(p.ctx, token.computed, bytes) orelse return stop;
            if (shaped.width == 0 or shaped.line_height == 0 or (segment_line != null and segment_line.? != shaped.line_height)) return stop;
            segment_line = shaped.line_height;
            segmented_advance = try std.math.add(u32, segmented_advance, shaped.width);
            @memcpy(complete[i][len..][0..bytes.len], bytes);
            token_rows[i][k] = .{ .id = @as(u32, part) + 1, .text = complete[i][len..][0..bytes.len] };
            len += bytes.len;
        }
        const natural_line = if (nt != 0) checked: {
            const row = p.shape(p.ctx, line.computed, complete[i][0..len]) orelse return stop;
            if (row.width == 0 or row.line_height == 0 or row.line_height != segment_line or
                (profile == .fitted and segmented_advance > code_offer)) return stop;
            if (common_strut != null and common_strut.? != row.line_height) return stop;
            common_strut = row.line_height;
            break :checked row.line_height;
        } else 0;
        if (profile == .fitted) {
            const minimum = if (ls.min_height) |v| b: {
                if (v != .px or v.px > 32768) return stop;
                break :b v.px * 64;
            } else 0;
            if (minimum > natural_line or (minimum != 0 and i + 1 == count)) return stop;
            out.rows[i] = .{ .node = node, .natural_width = segmented_advance, .block_size = natural_line };
            total = try std.math.add(u32, total, natural_line);
        } else {
            contracts[i] = .{ .source = @as(u32, node) + 1, .parent = @as(u32, code.node) + 1, .style = ls, .wide = line.wide, .tokens = token_rows[i][0..nt], .glyph_strut = if (nt == 0) null else natural_line };
        }
    }
    if (profile == .stock_overlay) {
        if (shell_pad.left != shell_pad.right or shell_pad.top != shell_pad.bottom or
            pre_pad.left != pre_pad.right or pre_pad.top != pre_pad.bottom) return stop;
        const m = ReMeasure{ .computed = code.computed, .provider = p };
        var measured: [16]rows.Row = undefined;
        const result = try rows.format(.{
            .item = @as(u32, owner.node) + 1,
            .shell = @as(u32, shell.node) + 1,
            .header = @as(u32, header.node) + 1,
            .port = @as(u32, pre.node) + 1,
            .code = @as(u32, code.node) + 1,
            .used_inline = offer,
            .shell_inline_pad = shell_pad.left,
            .shell_block_pad = shell_pad.top,
            .measured_header_block = header_block,
            .port_inline_pad = pre_pad.left,
            .port_block_pad = pre_pad.top,
            .line_strut = common_strut orelse return stop,
            .no_soft_wrap = true,
            .true_overflow_auto = true,
        }, contracts[0..count], .{ .ctx = &m, .advance = ReMeasure.at }, .exact_overlay_scrollbar, &measured);
        out.scroll = result.scroll;
        total = result.scroll.natural_block;
        for (measured[0..count], out.rows[0..count]) |v, *r| r.* = .{
            .node = @intCast(v.source - 1),
            .natural_width = v.placement.text_width,
            .block_size = v.placement.box.h,
            .paint = v.ink,
            .position = v.placement,
            .clip = v.clip,
        };
    }
    out.count = count;
    out.block_size = total;
}

const ReMeasure = struct {
    computed: css.Computed,
    provider: Provider,
    fn at(raw: *const anyopaque, text_: []const u8) ?u32 {
        const self: *const ReMeasure = @ptrCast(@alignCast(raw));
        const m = self.provider.shape(self.provider.ctx, self.computed, text_) orelse return null;
        return m.width;
    }
};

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

const HighlightExample = struct {
    source: []const u8,
    invalid_blank: bool = false,
    const sample_text = "<div><div><div><div><div>Title</div><button>Copy</button></div><div><pre><code><span></span><span><span>&lt;code&gt;</span><span>            very long line</span></span></code></pre></div></div></div></div>";
    fn styles(raw: *const anyopaque, node: u16, _: css.Computed) !Winner {
        const self: *const HighlightExample = @ptrCast(@alignCast(raw));
        var v: css.Computed = .{ .font_px = 14 };
        switch (node) {
            1, 8, 13, 15 => {},
            2 => {
                v.style.padding_top = .{ .px = 4 };
                v.style.padding_bottom = .{ .px = 4 };
                v.style.padding_left = .{ .px = 4 };
                v.style.padding_right = .{ .px = 4 };
            },
            3 => v.style.position = .relative,
            4 => {
                v.style.padding_top = .{ .px = 2 };
                v.style.padding_bottom = .{ .px = 6 };
            },
            6 => v.style.position = .absolute,
            9 => {
                v.style.display = .flex;
                v.style.overflow_x = .auto;
                v.style.overflow_y = .auto;
                v.style.padding_top = .{ .px = 20 };
                v.style.padding_bottom = .{ .px = 20 };
                v.style.padding_left = .{ .px = 20 };
                v.style.padding_right = .{ .px = 20 };
            },
            10 => {
                v.style.flex_grow = 1;
                v.style.flex_shrink = 0;
            },
            11 => {
                v.style.display = .block;
                if (!self.invalid_blank) v.style.min_height = .{ .px = 20 };
            },
            12 => {
                v.style.display = .block;
                v.style.margin_left = .{ .px = -20 };
                v.style.margin_right = .{ .px = -20 };
                v.style.padding_left = .{ .px = 18 };
                v.style.padding_right = .{ .px = 20 };
                var border: css.Borders = .{};
                border.edges[3] = .{ .width = 2, .style = .solid, .color = .current_color };
                v.style.borders = border;
            },
            else => return stop,
        }
        return .{ .node = node, .computed = v };
    }
    fn decode(_: *const anyopaque, raw: []const u8, out: []u8) ?[]const u8 {
        if (!std.mem.eql(u8, raw, "&lt;code&gt;") or out.len < 6) return null;
        @memcpy(out[0..6], "<code>");
        return out[0..6];
    }
};
test "overlay panel keeps source blanks, decoded tokens, clipped highlight, and copy identity" {
    const doc = try dom.parse(std.testing.allocator, HighlightExample.sample_text, .{});
    defer doc.deinit(std.testing.allocator);
    var fixture: HighlightExample = .{ .source = HighlightExample.sample_text };
    const p: Provider = .{ .ctx = &fixture, .winner = HighlightExample.styles, .shape = Example.shape, .decode_ascii = HighlightExample.decode };
    const o: Winner = .{ .node = 0, .computed = .{} };
    const got = try queryWithOverlayScrollbar(doc, o, 60 * 64, p);
    try std.testing.expectEqual(@as(u32, 116 * 64), got.block_size);
    try std.testing.expectEqual(@as(?u16, 6), got.absolute_control);
    try std.testing.expectEqual(@as(usize, 2), got.count);
    try std.testing.expectEqual(@as(u32, 0), got.rows[0].natural_width);
    try std.testing.expect(got.rows[0].paint == .blank);
    try std.testing.expect(got.rows[1].paint == .highlighted);
    try std.testing.expectEqual(got.scroll.?.scrollport.w, got.rows[1].clip.?.w);
    try std.testing.expect(got.rows[1].position.?.box.w > got.rows[1].clip.?.w);
    try std.testing.expectError(stop, query(doc, o, 60 * 64, p));
    fixture.invalid_blank = true;
    try std.testing.expectError(error.UnprovedCodeRows, queryWithOverlayScrollbar(doc, o, 60 * 64, p));
}
