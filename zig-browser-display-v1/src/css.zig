const std = @import("std");
const assert = std.debug.assert;
const html = @import("html.zig");

pub const max_rules: usize = 256;
pub const max_selectors_per_rule: usize = 8;
pub const max_parts_per_selector: usize = 8;
pub const max_decls_per_rule: usize = 24;
pub const max_ident_bytes: usize = 48;
pub const max_value_bytes: usize = 64;

pub const Color = struct {
    r: u8 = 0,
    g: u8 = 0,
    b: u8 = 0,
    a: u8 = 0,

    pub const transparent: Color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const white: Color = .{ .r = 255, .g = 255, .b = 255, .a = 255 };
    pub const black: Color = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    pub const default_text: Color = .{ .r = 24, .g = 28, .b = 36, .a = 255 };
    pub const default_link: Color = .{ .r = 29, .g = 78, .b = 216, .a = 255 };

    pub fn isTransparent(self: Color) bool {
        return self.a == 0;
    }

    pub fn toRgbaF32(self: Color) [4]f32 {
        return .{
            @as(f32, @floatFromInt(self.r)) / 255.0,
            @as(f32, @floatFromInt(self.g)) / 255.0,
            @as(f32, @floatFromInt(self.b)) / 255.0,
            @as(f32, @floatFromInt(self.a)) / 255.0,
        };
    }

    pub fn eql(self: Color, other: Color) bool {
        return self.r == other.r and self.g == other.g and self.b == other.b and self.a == other.a;
    }
};

pub const Edges = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    pub fn all(v: f32) Edges {
        return .{ .top = v, .right = v, .bottom = v, .left = v };
    }
};

pub const Display = enum(u8) {
    block,
    inline_flow,
    flex,
    none,
};

pub const FlexDirection = enum(u8) {
    row,
    column,
};

pub const JustifyContent = enum(u8) {
    flex_start,
    center,
    flex_end,
    space_between,
    space_around,
};

pub const AlignItems = enum(u8) {
    stretch,
    flex_start,
    center,
    flex_end,
};

pub const Overflow = enum(u8) {
    visible,
    hidden,
    scroll,
    auto,
};

pub const FontWeight = enum(u8) {
    normal,
    bold,
};

pub const ComputedStyle = struct {
    display: Display = .block,
    flex_direction: FlexDirection = .row,
    justify_content: JustifyContent = .flex_start,
    align_items: AlignItems = .stretch,
    flex_grow: f32 = 0,
    flex_wrap: bool = false,
    gap: f32 = 0,
    margin: Edges = .{},
    margin_auto_left: bool = false,
    margin_auto_right: bool = false,
    padding: Edges = .{},
    border_width: f32 = 0,
    border_color: Color = Color.transparent,
    border_radius: f32 = 0,
    background_color: Color = Color.transparent,
    color: Color = Color.default_text,
    font_size: f32 = 14,
    font_weight: FontWeight = .normal,
    line_height: f32 = 1.45,
    width: ?f32 = null,
    width_pct: ?f32 = null,
    max_width: ?f32 = null,
    min_width: ?f32 = null,
    height: ?f32 = null,
    overflow_y: Overflow = .visible,
};

pub const Specificity = struct {
    ids: u16 = 0,
    classes: u16 = 0,
    tags: u16 = 0,
    order: u16 = 0,

    pub fn greaterThan(self: Specificity, other: Specificity) bool {
        if (self.ids != other.ids) return self.ids > other.ids;
        if (self.classes != other.classes) return self.classes > other.classes;
        if (self.tags != other.tags) return self.tags > other.tags;
        return self.order >= other.order;
    }
};

const Combinator = enum(u8) {
    none,
    descendant,
    child,
};

const SimpleSelector = struct {
    has_tag: bool = false,
    universal: bool = false,
    tag: html.Tag = .unknown,
    id_buf: [max_ident_bytes]u8 = @splat(0),
    id_len: u8 = 0,
    class_buf: [max_ident_bytes]u8 = @splat(0),
    class_len: u8 = 0,
    class2_buf: [max_ident_bytes]u8 = @splat(0),
    class2_len: u8 = 0,
    combinator_from_prev: Combinator = .none,

    fn idSlice(self: *const SimpleSelector) []const u8 {
        return self.id_buf[0..self.id_len];
    }

    fn classSlice(self: *const SimpleSelector) []const u8 {
        return self.class_buf[0..self.class_len];
    }

    fn class2Slice(self: *const SimpleSelector) []const u8 {
        return self.class2_buf[0..self.class2_len];
    }
};

const Selector = struct {
    parts: [max_parts_per_selector]SimpleSelector = @splat(.{}),
    part_count: u8 = 0,
    specificity: Specificity = .{},
};

const Decl = struct {
    name_buf: [max_ident_bytes]u8 = @splat(0),
    name_len: u8 = 0,
    val_buf: [max_value_bytes]u8 = @splat(0),
    val_len: u8 = 0,

    fn name(self: *const Decl) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    fn val(self: *const Decl) []const u8 {
        return self.val_buf[0..self.val_len];
    }
};

const Rule = struct {
    selectors: [max_selectors_per_rule]Selector = @splat(.{}),
    selector_count: u8 = 0,
    decls: [max_decls_per_rule]Decl = @splat(.{}),
    decl_count: u8 = 0,
    order: u16 = 0,
};

pub const Stylesheet = struct {
    rules: [max_rules]Rule = undefined,
    rule_count: u16 = 0,

    pub fn init() Stylesheet {
        return .{ .rules = undefined, .rule_count = 0 };
    }

    pub fn reset(self: *Stylesheet) void {
        self.rule_count = 0;
    }

    pub fn parseAppend(self: *Stylesheet, css_src: []const u8) void {
        var i: usize = 0;
        while (i < css_src.len) {
            i = skipWsAndComments(css_src, i);
            if (i >= css_src.len) break;

            if (css_src[i] == '@') {
                i = skipAtRule(css_src, i);
                continue;
            }

            const sel_start = i;
            while (i < css_src.len and css_src[i] != '{' and css_src[i] != '}') : (i += 1) {}
            if (i >= css_src.len or css_src[i] != '{') {
                if (i < css_src.len) i += 1;
                continue;
            }
            const sel_raw = std.mem.trim(u8, css_src[sel_start..i], " \t\r\n");
            i += 1;

            const body_start = i;
            var depth: usize = 1;
            while (i < css_src.len and depth > 0) : (i += 1) {
                if (css_src[i] == '{') {
                    depth += 1;
                } else if (css_src[i] == '}') {
                    depth -= 1;
                }
            }
            const body_end = if (depth == 0 and i > 0) i - 1 else i;
            const body_raw = css_src[body_start..body_end];

            if (self.rule_count >= max_rules or sel_raw.len == 0) continue;

            var rule: Rule = .{ .order = self.rule_count };
            parseSelectorList(sel_raw, self.rule_count, &rule);
            parseDeclBlock(body_raw, &rule);
            if (rule.selector_count > 0 and rule.decl_count > 0) {
                self.rules[self.rule_count] = rule;
                self.rule_count += 1;
            }
        }
    }
};

pub const StyleTree = struct {
    styles: [html.max_nodes]ComputedStyle = undefined,
    count: u16 = 0,

    pub fn get(self: *const StyleTree, node_id: u16) *const ComputedStyle {
        assert(node_id < self.count);
        return &self.styles[node_id];
    }
};

pub fn computeStyles(doc: *const html.Document, sheet: *const Stylesheet, out: *StyleTree) void {
    assert(doc.node_count <= html.max_nodes);
    out.count = doc.node_count;

    var idx: u16 = 0;
    while (idx < doc.node_count) : (idx += 1) {
        const node = &doc.nodes[idx];
        var style: ComputedStyle = .{};

        if (node.parent != html.null_node) {
            assert(node.parent < idx);
            const parent_style = &out.styles[node.parent];
            style.color = parent_style.color;
            style.font_size = parent_style.font_size;
            style.font_weight = parent_style.font_weight;
            style.line_height = parent_style.line_height;
        }

        if (node.kind == .document) {
            style.display = .block;
            out.styles[idx] = style;
            continue;
        }

        if (node.kind == .text) {
            style.display = .inline_flow;
            out.styles[idx] = style;
            continue;
        }

        applyUaDefaults(node.tag, &style);

        const Match = struct {
            rule_idx: u16,
            spec: Specificity,
        };
        var matches: [64]Match = undefined;
        var match_count: usize = 0;

        var r: u16 = 0;
        while (r < sheet.rule_count) : (r += 1) {
            const rule = &sheet.rules[r];
            var best_spec: ?Specificity = null;
            var s: u8 = 0;
            while (s < rule.selector_count) : (s += 1) {
                if (selectorMatches(doc, idx, &rule.selectors[s])) {
                    const sp = rule.selectors[s].specificity;
                    if (best_spec == null or sp.greaterThan(best_spec.?)) {
                        best_spec = sp;
                    }
                }
            }
            if (best_spec) |sp| {
                if (match_count < matches.len) {
                    matches[match_count] = .{ .rule_idx = r, .spec = sp };
                    match_count += 1;
                }
            }
        }

        // Insertion sort matches by ascending specificity so higher specificity wins.
        var a: usize = 1;
        while (a < match_count) : (a += 1) {
            const key = matches[a];
            var b: usize = a;
            while (b > 0 and matches[b - 1].spec.greaterThan(key.spec)) : (b -= 1) {
                matches[b] = matches[b - 1];
            }
            matches[b] = key;
        }

        var m: usize = 0;
        while (m < match_count) : (m += 1) {
            const rule = &sheet.rules[matches[m].rule_idx];
            var d: u8 = 0;
            while (d < rule.decl_count) : (d += 1) {
                applyDecl(rule.decls[d].name(), rule.decls[d].val(), &style);
            }
        }

        if (doc.getAttr(idx, "style")) |inline_style| {
            var inline_rule: Rule = .{};
            parseDeclBlock(inline_style, &inline_rule);
            var d: u8 = 0;
            while (d < inline_rule.decl_count) : (d += 1) {
                applyDecl(inline_rule.decls[d].name(), inline_rule.decls[d].val(), &style);
            }
        }

        out.styles[idx] = style;
    }
}

fn applyUaDefaults(tag: html.Tag, s: *ComputedStyle) void {
    switch (tag) {
        .head, .title, .meta, .link, .style, .script => {
            s.display = .none;
        },
        .body => {
            s.display = .block;
            s.background_color = Color.white;
            s.color = Color.default_text;
            s.font_size = 14;
            s.line_height = 1.45;
        },
        .h1 => {
            s.display = .block;
            s.font_size = 26;
            s.font_weight = .bold;
            s.margin = .{ .top = 12, .bottom = 10, .left = 0, .right = 0 };
        },
        .h2 => {
            s.display = .block;
            s.font_size = 20;
            s.font_weight = .bold;
            s.margin = .{ .top = 12, .bottom = 8, .left = 0, .right = 0 };
        },
        .h3 => {
            s.display = .block;
            s.font_size = 16;
            s.font_weight = .bold;
            s.margin = .{ .top = 10, .bottom = 6, .left = 0, .right = 0 };
        },
        .h4 => {
            s.display = .block;
            s.font_size = 14;
            s.font_weight = .bold;
            s.margin = .{ .top = 8, .bottom = 4, .left = 0, .right = 0 };
        },
        .p => {
            s.display = .block;
            s.margin = .{ .top = 6, .bottom = 10, .left = 0, .right = 0 };
        },
        .ul, .ol => {
            s.display = .block;
            s.padding = .{ .top = 0, .right = 0, .bottom = 0, .left = 20 };
            s.margin = .{ .top = 6, .bottom = 10, .left = 0, .right = 0 };
        },
        .li => {
            s.display = .block;
            s.margin = .{ .top = 2, .bottom = 4, .left = 0, .right = 0 };
        },
        .a => {
            s.display = .inline_flow;
            s.color = Color.default_link;
        },
        .strong => {
            s.display = .inline_flow;
            s.font_weight = .bold;
        },
        .span, .em, .code, .label => {
            s.display = .inline_flow;
        },
        .pre => {
            s.display = .block;
            s.padding = Edges.all(10);
            s.background_color = .{ .r = 241, .g = 245, .b = 249, .a = 255 };
            s.margin = .{ .top = 6, .bottom = 10, .left = 0, .right = 0 };
        },
        .input => {
            s.display = .block;
            s.height = 34;
            s.padding = .{ .top = 6, .right = 10, .bottom = 6, .left = 10 };
            s.border_width = 1;
            s.border_color = .{ .r = 148, .g = 163, .b = 184, .a = 255 };
            s.background_color = Color.white;
        },
        .button => {
            s.display = .block;
            s.padding = .{ .top = 8, .right = 14, .bottom = 8, .left = 14 };
            s.border_width = 1;
            s.border_color = .{ .r = 37, .g = 99, .b = 235, .a = 255 };
            s.background_color = .{ .r = 37, .g = 99, .b = 235, .a = 255 };
            s.color = Color.white;
            s.font_weight = .bold;
        },
        .img => {
            s.display = .block;
            s.width = 160;
            s.height = 96;
            s.background_color = .{ .r = 226, .g = 232, .b = 240, .a = 255 };
            s.border_width = 1;
            s.border_color = .{ .r = 148, .g = 163, .b = 184, .a = 255 };
        },
        .hr => {
            s.display = .block;
            s.height = 1;
            s.background_color = .{ .r = 203, .g = 213, .b = 225, .a = 255 };
            s.margin = .{ .top = 8, .bottom = 8, .left = 0, .right = 0 };
        },
        else => {
            s.display = .block;
        },
    }
}

fn selectorMatches(doc: *const html.Document, node_id: u16, sel: *const Selector) bool {
    if (sel.part_count == 0) return false;
    var part_idx: usize = sel.part_count - 1;
    if (!simpleMatches(doc, node_id, &sel.parts[part_idx])) return false;

    var cur = node_id;
    while (part_idx > 0) {
        const comb = sel.parts[part_idx].combinator_from_prev;
        part_idx -= 1;
        const target_part = &sel.parts[part_idx];
        const parent = doc.nodes[cur].parent;
        if (parent == html.null_node) return false;

        if (comb == .child) {
            if (!simpleMatches(doc, parent, target_part)) return false;
            cur = parent;
        } else {
            var anc = parent;
            var found = false;
            while (anc != html.null_node) {
                if (doc.nodes[anc].kind == .element and simpleMatches(doc, anc, target_part)) {
                    cur = anc;
                    found = true;
                    break;
                }
                anc = doc.nodes[anc].parent;
            }
            if (!found) return false;
        }
    }
    return true;
}

fn simpleMatches(doc: *const html.Document, node_id: u16, part: *const SimpleSelector) bool {
    const node = &doc.nodes[node_id];
    if (node.kind != .element) return false;
    if (part.has_tag and node.tag != part.tag) return false;
    if (part.id_len > 0) {
        const id_val = doc.getAttr(node_id, "id") orelse return false;
        if (!std.mem.eql(u8, id_val, part.idSlice())) return false;
    }
    if (part.class_len > 0) {
        if (!doc.hasClass(node_id, part.classSlice())) return false;
    }
    if (part.class2_len > 0) {
        if (!doc.hasClass(node_id, part.class2Slice())) return false;
    }
    return true;
}

fn parseSelectorList(raw: []const u8, order: u16, rule: *Rule) void {
    var it = std.mem.splitScalar(u8, raw, ',');
    while (it.next()) |piece| {
        if (rule.selector_count >= max_selectors_per_rule) break;
        const trimmed = std.mem.trim(u8, piece, " \t\r\n");
        if (trimmed.len == 0) continue;
        var sel: Selector = .{ .specificity = .{ .order = order } };
        if (parseSingleSelector(trimmed, &sel)) {
            rule.selectors[rule.selector_count] = sel;
            rule.selector_count += 1;
        }
    }
}

fn parseSingleSelector(raw: []const u8, sel: *Selector) bool {
    var i: usize = 0;
    var next_comb: Combinator = .none;
    while (i < raw.len) {
        var saw_ws = false;
        while (i < raw.len and isSpace(raw[i])) : (i += 1) saw_ws = true;
        if (i >= raw.len) break;

        if (raw[i] == '>') {
            next_comb = .child;
            i += 1;
            continue;
        }
        if (saw_ws and sel.part_count > 0 and next_comb == .none) {
            next_comb = .descendant;
        }

        const start = i;
        while (i < raw.len and !isSpace(raw[i]) and raw[i] != '>') : (i += 1) {}
        const token = raw[start..i];
        if (token.len == 0 or sel.part_count >= max_parts_per_selector) return false;

        var part: SimpleSelector = .{ .combinator_from_prev = next_comb };
        next_comb = .none;

        var p: usize = 0;
        while (p < token.len) {
            const c = token[p];
            if (c == '*') {
                part.universal = true;
                p += 1;
            } else if (c == '#') {
                p += 1;
                const s = p;
                while (p < token.len and token[p] != '.' and token[p] != '#' and token[p] != ':') : (p += 1) {}
                const id_txt = token[s..p];
                const n = @min(id_txt.len, max_ident_bytes);
                @memcpy(part.id_buf[0..n], id_txt[0..n]);
                part.id_len = @intCast(n);
                sel.specificity.ids += 1;
            } else if (c == '.') {
                p += 1;
                const s = p;
                while (p < token.len and token[p] != '.' and token[p] != '#' and token[p] != ':') : (p += 1) {}
                const cls_txt = token[s..p];
                const n = @min(cls_txt.len, max_ident_bytes);
                if (part.class_len == 0) {
                    @memcpy(part.class_buf[0..n], cls_txt[0..n]);
                    part.class_len = @intCast(n);
                } else if (part.class2_len == 0) {
                    @memcpy(part.class2_buf[0..n], cls_txt[0..n]);
                    part.class2_len = @intCast(n);
                }
                sel.specificity.classes += 1;
            } else if (c == ':') {
                // Ignore pseudo-classes for static display pass, do not match :hover.
                return false;
            } else {
                const s = p;
                while (p < token.len and token[p] != '.' and token[p] != '#' and token[p] != ':') : (p += 1) {}
                const tag_txt = token[s..p];
                part.has_tag = true;
                part.tag = html.Tag.fromName(tag_txt);
                sel.specificity.tags += 1;
            }
        }

        sel.parts[sel.part_count] = part;
        sel.part_count += 1;
    }
    return sel.part_count > 0;
}

fn parseDeclBlock(raw: []const u8, rule: *Rule) void {
    var i: usize = 0;
    while (i < raw.len) {
        i = skipWsAndComments(raw, i);
        if (i >= raw.len) break;
        const semi_or_end = std.mem.indexOfScalarPos(u8, raw, i, ';') orelse raw.len;
        const stmt = std.mem.trim(u8, raw[i..semi_or_end], " \t\r\n");
        i = if (semi_or_end < raw.len) semi_or_end + 1 else raw.len;
        if (stmt.len == 0) continue;

        const colon = std.mem.indexOfScalar(u8, stmt, ':') orelse continue;
        const prop = std.mem.trim(u8, stmt[0..colon], " \t\r\n");
        var val = std.mem.trim(u8, stmt[colon + 1 ..], " \t\r\n");
        if (std.mem.endsWith(u8, val, "!important")) {
            val = std.mem.trim(u8, val[0 .. val.len - "!important".len], " \t\r\n");
        }
        if (prop.len == 0 or val.len == 0 or rule.decl_count >= max_decls_per_rule) continue;

        var decl: Decl = .{};
        const pn = @min(prop.len, max_ident_bytes);
        for (prop[0..pn], 0..) |ch, k| decl.name_buf[k] = std.ascii.toLower(ch);
        decl.name_len = @intCast(pn);
        const vn = @min(val.len, max_value_bytes);
        @memcpy(decl.val_buf[0..vn], val[0..vn]);
        decl.val_len = @intCast(vn);
        rule.decls[rule.decl_count] = decl;
        rule.decl_count += 1;
    }
}

fn applyDecl(prop: []const u8, val: []const u8, s: *ComputedStyle) void {
    if (std.mem.eql(u8, prop, "display")) {
        if (std.ascii.eqlIgnoreCase(val, "block")) s.display = .block else if (std.ascii.eqlIgnoreCase(val, "inline") or std.ascii.eqlIgnoreCase(val, "inline-block")) s.display = .inline_flow else if (std.ascii.eqlIgnoreCase(val, "flex")) s.display = .flex else if (std.ascii.eqlIgnoreCase(val, "none")) s.display = .none;
    } else if (std.mem.eql(u8, prop, "flex-direction")) {
        if (std.ascii.eqlIgnoreCase(val, "row")) s.flex_direction = .row else if (std.ascii.eqlIgnoreCase(val, "column")) s.flex_direction = .column;
    } else if (std.mem.eql(u8, prop, "justify-content")) {
        if (std.ascii.eqlIgnoreCase(val, "flex-start") or std.ascii.eqlIgnoreCase(val, "start")) s.justify_content = .flex_start else if (std.ascii.eqlIgnoreCase(val, "center")) s.justify_content = .center else if (std.ascii.eqlIgnoreCase(val, "flex-end") or std.ascii.eqlIgnoreCase(val, "end")) s.justify_content = .flex_end else if (std.ascii.eqlIgnoreCase(val, "space-between")) s.justify_content = .space_between else if (std.ascii.eqlIgnoreCase(val, "space-around")) s.justify_content = .space_around;
    } else if (std.mem.eql(u8, prop, "align-items")) {
        if (std.ascii.eqlIgnoreCase(val, "stretch")) s.align_items = .stretch else if (std.ascii.eqlIgnoreCase(val, "flex-start") or std.ascii.eqlIgnoreCase(val, "start")) s.align_items = .flex_start else if (std.ascii.eqlIgnoreCase(val, "center")) s.align_items = .center else if (std.ascii.eqlIgnoreCase(val, "flex-end") or std.ascii.eqlIgnoreCase(val, "end")) s.align_items = .flex_end;
    } else if (std.mem.eql(u8, prop, "flex-wrap")) {
        s.flex_wrap = std.ascii.eqlIgnoreCase(val, "wrap");
    } else if (std.mem.eql(u8, prop, "flex") or std.mem.eql(u8, prop, "flex-grow")) {
        var it = std.mem.tokenizeAny(u8, val, " \t");
        if (it.next()) |first| {
            if (std.fmt.parseFloat(f32, first)) |num| {
                s.flex_grow = @max(0, num);
            } else |_| {}
        }
    } else if (std.mem.eql(u8, prop, "gap") or std.mem.eql(u8, prop, "column-gap") or std.mem.eql(u8, prop, "row-gap")) {
        if (parsePx(val, s.font_size)) |px| s.gap = @max(0, px);
    } else if (std.mem.eql(u8, prop, "margin")) {
        parseMarginShorthand(val, s);
    } else if (std.mem.eql(u8, prop, "margin-top")) {
        if (parsePx(val, s.font_size)) |px| s.margin.top = px;
    } else if (std.mem.eql(u8, prop, "margin-right")) {
        if (std.ascii.eqlIgnoreCase(val, "auto")) {
            s.margin_auto_right = true;
        } else if (parsePx(val, s.font_size)) |px| {
            s.margin.right = px;
            s.margin_auto_right = false;
        }
    } else if (std.mem.eql(u8, prop, "margin-bottom")) {
        if (parsePx(val, s.font_size)) |px| s.margin.bottom = px;
    } else if (std.mem.eql(u8, prop, "margin-left")) {
        if (std.ascii.eqlIgnoreCase(val, "auto")) {
            s.margin_auto_left = true;
        } else if (parsePx(val, s.font_size)) |px| {
            s.margin.left = px;
            s.margin_auto_left = false;
        }
    } else if (std.mem.eql(u8, prop, "padding")) {
        parseEdgesShorthand(val, s.font_size, &s.padding);
    } else if (std.mem.eql(u8, prop, "padding-top")) {
        if (parsePx(val, s.font_size)) |px| s.padding.top = @max(0, px);
    } else if (std.mem.eql(u8, prop, "padding-right")) {
        if (parsePx(val, s.font_size)) |px| s.padding.right = @max(0, px);
    } else if (std.mem.eql(u8, prop, "padding-bottom")) {
        if (parsePx(val, s.font_size)) |px| s.padding.bottom = @max(0, px);
    } else if (std.mem.eql(u8, prop, "padding-left")) {
        if (parsePx(val, s.font_size)) |px| s.padding.left = @max(0, px);
    } else if (std.mem.eql(u8, prop, "border")) {
        parseBorderShorthand(val, s);
    } else if (std.mem.eql(u8, prop, "border-width")) {
        if (parsePx(val, s.font_size)) |px| s.border_width = @max(0, px);
    } else if (std.mem.eql(u8, prop, "border-color")) {
        if (parseColor(val)) |c| s.border_color = c;
    } else if (std.mem.eql(u8, prop, "border-radius")) {
        if (parsePx(val, s.font_size)) |px| s.border_radius = @max(0, px);
    } else if (std.mem.eql(u8, prop, "background-color") or std.mem.eql(u8, prop, "background")) {
        var it = std.mem.tokenizeAny(u8, val, " \t");
        while (it.next()) |tok| {
            if (parseColor(tok)) |c| {
                s.background_color = c;
                break;
            }
        }
    } else if (std.mem.eql(u8, prop, "color")) {
        if (parseColor(val)) |c| s.color = c;
    } else if (std.mem.eql(u8, prop, "font-size")) {
        if (parsePx(val, s.font_size)) |px| s.font_size = std.math.clamp(px, 8, 72);
    } else if (std.mem.eql(u8, prop, "font-weight")) {
        if (std.ascii.eqlIgnoreCase(val, "bold") or std.mem.eql(u8, val, "600") or std.mem.eql(u8, val, "700") or std.mem.eql(u8, val, "800")) {
            s.font_weight = .bold;
        } else {
            s.font_weight = .normal;
        }
    } else if (std.mem.eql(u8, prop, "line-height")) {
        if (std.fmt.parseFloat(f32, val)) |lh| {
            s.line_height = std.math.clamp(lh, 1.0, 3.0);
        } else |_| {}
    } else if (std.mem.eql(u8, prop, "width")) {
        if (parsePct(val)) |pct| {
            s.width_pct = pct;
            s.width = null;
        } else if (parsePx(val, s.font_size)) |px| {
            s.width = @max(0, px);
            s.width_pct = null;
        }
    } else if (std.mem.eql(u8, prop, "max-width")) {
        if (parsePx(val, s.font_size)) |px| s.max_width = @max(0, px);
    } else if (std.mem.eql(u8, prop, "min-width")) {
        if (parsePx(val, s.font_size)) |px| s.min_width = @max(0, px);
    } else if (std.mem.eql(u8, prop, "height")) {
        if (parsePx(val, s.font_size)) |px| s.height = @max(0, px);
    } else if (std.mem.eql(u8, prop, "overflow") or std.mem.eql(u8, prop, "overflow-y")) {
        if (std.ascii.eqlIgnoreCase(val, "hidden")) s.overflow_y = .hidden else if (std.ascii.eqlIgnoreCase(val, "scroll")) s.overflow_y = .scroll else if (std.ascii.eqlIgnoreCase(val, "auto")) s.overflow_y = .auto else s.overflow_y = .visible;
    }
}

fn parseMarginShorthand(val: []const u8, s: *ComputedStyle) void {
    var toks: [4][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.tokenizeAny(u8, val, " \t");
    while (it.next()) |t| {
        if (n < 4) {
            toks[n] = t;
            n += 1;
        }
    }
    if (n == 0) return;
    s.margin_auto_left = false;
    s.margin_auto_right = false;
    switch (n) {
        1 => {
            if (std.ascii.eqlIgnoreCase(toks[0], "auto")) {
                s.margin_auto_left = true;
                s.margin_auto_right = true;
            } else if (parsePx(toks[0], s.font_size)) |v| {
                s.margin = Edges.all(v);
            }
        },
        2 => {
            if (parsePx(toks[0], s.font_size)) |v| {
                s.margin.top = v;
                s.margin.bottom = v;
            }
            if (std.ascii.eqlIgnoreCase(toks[1], "auto")) {
                s.margin_auto_left = true;
                s.margin_auto_right = true;
                s.margin.left = 0;
                s.margin.right = 0;
            } else if (parsePx(toks[1], s.font_size)) |h| {
                s.margin.left = h;
                s.margin.right = h;
            }
        },
        3 => {
            if (parsePx(toks[0], s.font_size)) |v| s.margin.top = v;
            if (std.ascii.eqlIgnoreCase(toks[1], "auto")) {
                s.margin_auto_left = true;
                s.margin_auto_right = true;
            } else if (parsePx(toks[1], s.font_size)) |h| {
                s.margin.left = h;
                s.margin.right = h;
            }
            if (parsePx(toks[2], s.font_size)) |v| s.margin.bottom = v;
        },
        else => {
            if (parsePx(toks[0], s.font_size)) |v| s.margin.top = v;
            if (std.ascii.eqlIgnoreCase(toks[1], "auto")) s.margin_auto_right = true else if (parsePx(toks[1], s.font_size)) |v| s.margin.right = v;
            if (parsePx(toks[2], s.font_size)) |v| s.margin.bottom = v;
            if (std.ascii.eqlIgnoreCase(toks[3], "auto")) s.margin_auto_left = true else if (parsePx(toks[3], s.font_size)) |v| s.margin.left = v;
        },
    }
}

fn parseEdgesShorthand(val: []const u8, font_size: f32, out: *Edges) void {
    var vals: [4]f32 = @splat(0);
    var n: usize = 0;
    var it = std.mem.tokenizeAny(u8, val, " \t");
    while (it.next()) |t| {
        if (n < 4) {
            vals[n] = @max(0, parsePx(t, font_size) orelse 0);
            n += 1;
        }
    }
    switch (n) {
        1 => out.* = Edges.all(vals[0]),
        2 => out.* = .{ .top = vals[0], .right = vals[1], .bottom = vals[0], .left = vals[1] },
        3 => out.* = .{ .top = vals[0], .right = vals[1], .bottom = vals[2], .left = vals[1] },
        4 => out.* = .{ .top = vals[0], .right = vals[1], .bottom = vals[2], .left = vals[3] },
        else => {},
    }
}

fn parseBorderShorthand(val: []const u8, s: *ComputedStyle) void {
    if (std.ascii.eqlIgnoreCase(val, "none") or std.mem.eql(u8, val, "0")) {
        s.border_width = 0;
        s.border_color = Color.transparent;
        return;
    }
    var it = std.mem.tokenizeAny(u8, val, " \t");
    while (it.next()) |tok| {
        if (parseColor(tok)) |c| {
            s.border_color = c;
        } else if (parsePx(tok, s.font_size)) |px| {
            s.border_width = @max(0, px);
        }
    }
}

fn parsePct(raw: []const u8) ?f32 {
    if (raw.len < 2 or raw[raw.len - 1] != '%') return null;
    const num = std.fmt.parseFloat(f32, raw[0 .. raw.len - 1]) catch return null;
    return std.math.clamp(num, 0, 100) / 100.0;
}

fn parsePx(raw: []const u8, font_size: f32) ?f32 {
    if (raw.len == 0) return null;
    if (std.mem.eql(u8, raw, "0")) return 0;
    if (std.mem.endsWith(u8, raw, "px")) {
        return std.fmt.parseFloat(f32, raw[0 .. raw.len - 2]) catch null;
    }
    if (std.mem.endsWith(u8, raw, "rem")) {
        const n = std.fmt.parseFloat(f32, raw[0 .. raw.len - 3]) catch return null;
        return n * 16.0;
    }
    if (std.mem.endsWith(u8, raw, "em")) {
        const n = std.fmt.parseFloat(f32, raw[0 .. raw.len - 2]) catch return null;
        return n * font_size;
    }
    return std.fmt.parseFloat(f32, raw) catch null;
}

pub fn parseColor(raw: []const u8) ?Color {
    if (raw.len == 0) return null;
    if (raw[0] == '#') {
        const hex = raw[1..];
        if (hex.len == 3) {
            const r = hexNibble(hex[0]) orelse return null;
            const g = hexNibble(hex[1]) orelse return null;
            const b = hexNibble(hex[2]) orelse return null;
            return .{ .r = r * 17, .g = g * 17, .b = b * 17, .a = 255 };
        }
        if (hex.len == 6) {
            const r = std.fmt.parseInt(u8, hex[0..2], 16) catch return null;
            const g = std.fmt.parseInt(u8, hex[2..4], 16) catch return null;
            const b = std.fmt.parseInt(u8, hex[4..6], 16) catch return null;
            return .{ .r = r, .g = g, .b = b, .a = 255 };
        }
        if (hex.len == 8) {
            const r = std.fmt.parseInt(u8, hex[0..2], 16) catch return null;
            const g = std.fmt.parseInt(u8, hex[2..4], 16) catch return null;
            const b = std.fmt.parseInt(u8, hex[4..6], 16) catch return null;
            const a = std.fmt.parseInt(u8, hex[6..8], 16) catch return null;
            return .{ .r = r, .g = g, .b = b, .a = a };
        }
        return null;
    }
    if (std.ascii.eqlIgnoreCase(raw, "transparent")) return Color.transparent;
    if (std.ascii.eqlIgnoreCase(raw, "white")) return Color.white;
    if (std.ascii.eqlIgnoreCase(raw, "black")) return Color.black;
    if (std.ascii.eqlIgnoreCase(raw, "red")) return .{ .r = 220, .g = 38, .b = 38, .a = 255 };
    if (std.ascii.eqlIgnoreCase(raw, "green")) return .{ .r = 22, .g = 163, .b = 74, .a = 255 };
    if (std.ascii.eqlIgnoreCase(raw, "blue")) return .{ .r = 37, .g = 99, .b = 235, .a = 255 };
    if (std.ascii.eqlIgnoreCase(raw, "gray") or std.ascii.eqlIgnoreCase(raw, "grey")) return .{ .r = 100, .g = 116, .b = 139, .a = 255 };
    if (std.ascii.eqlIgnoreCase(raw, "navy")) return .{ .r = 15, .g = 23, .b = 42, .a = 255 };
    if (std.ascii.eqlIgnoreCase(raw, "slate")) return .{ .r = 51, .g = 65, .b = 85, .a = 255 };
    return null;
}

fn hexNibble(ch: u8) ?u8 {
    return switch (ch) {
        '0'...'9' => ch - '0',
        'a'...'f' => ch - 'a' + 10,
        'A'...'F' => ch - 'A' + 10,
        else => null,
    };
}

fn skipWsAndComments(src: []const u8, start: usize) usize {
    var i = start;
    while (i < src.len) {
        if (isSpace(src[i])) {
            i += 1;
        } else if (i + 1 < src.len and src[i] == '/' and src[i + 1] == '*') {
            i += 2;
            while (i + 1 < src.len and !(src[i] == '*' and src[i + 1] == '/')) : (i += 1) {}
            i = @min(src.len, i + 2);
        } else {
            break;
        }
    }
    return i;
}

fn skipAtRule(src: []const u8, start: usize) usize {
    var i = start;
    while (i < src.len and src[i] != ';' and src[i] != '{') : (i += 1) {}
    if (i >= src.len) return src.len;
    if (src[i] == ';') return i + 1;
    var depth: usize = 1;
    i += 1;
    while (i < src.len and depth > 0) : (i += 1) {
        if (src[i] == '{') depth += 1 else if (src[i] == '}') depth -= 1;
    }
    return i;
}

fn isSpace(ch: u8) bool {
    return ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n';
}

test "css cascade specificity inheritance and inline styles" {
    var doc: html.Document = undefined;
    html.parse(
        "<html><body><main id=\"app\" class=\"shell\"><p class=\"lead\">Hi</p><div style=\"display:none\">X</div></main></body></html>",
        &doc,
    );

    var sheet = Stylesheet.init();
    sheet.parseAppend(
        \\body { color: #112233; font-size: 16px; }
        \\p { color: #ff0000; padding: 4px 8px; }
        \\.lead { color: #00aa55; }
        \\#app > p.lead { background-color: #f8fafc; border: 2px solid #cbd5e1; }
    );

    var styles: StyleTree = undefined;
    computeStyles(&doc, &sheet, &styles);

    var p_idx: ?u16 = null;
    var hidden_idx: ?u16 = null;
    var i: u16 = 0;
    while (i < doc.node_count) : (i += 1) {
        if (doc.nodes[i].kind == .element and doc.nodes[i].tag == .p) p_idx = i;
        if (doc.nodes[i].kind == .element and doc.nodes[i].tag == .div) hidden_idx = i;
    }
    try std.testing.expect(p_idx != null);
    try std.testing.expect(hidden_idx != null);

    const ps = styles.get(p_idx.?);
    try std.testing.expectEqual(@as(f32, 16), ps.font_size);
    try std.testing.expectEqual(@as(u8, 0x00), ps.color.r);
    try std.testing.expectEqual(@as(u8, 0xaa), ps.color.g);
    try std.testing.expectEqual(@as(f32, 2), ps.border_width);
    try std.testing.expectEqual(@as(f32, 4), ps.padding.top);
    try std.testing.expectEqual(@as(f32, 8), ps.padding.left);
    try std.testing.expectEqual(Display.none, styles.get(hidden_idx.?).display);
}
