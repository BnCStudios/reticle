//! Source-only roster for the independently formatted steps Grid. Neither
//! receipt allocates a layout record nor certifies descendant paint. Whole
//! half-open source subtrees survive the handoff, including dormant controls.
const std = @import("std");
const dom = @import("dom");
pub const Error = error{ UnprovedStepsOwner, MissingBadgeMeasurement };
pub const Interval = struct { first: u16, end: u32 };
pub const Triplet = struct {
    badge_wrap: Interval,
    badge: u16,
    stripe: u16,
    label: u16,
    label_text: u16,
    description: Interval,
    heading: Interval,
    paragraph: Interval,
    code_wrap: Interval,
    shell: u16,
    copy: Interval,
    copy_svg: [2]Interval,
    port: u16,
    code: Interval,
    lines: u16,
    tokens: u16,
    empty_lines: u16,
};
pub const Roster = struct {
    owner: Interval,
    triplets: [6]Triplet,
    len: usize,
};

const Children = struct {
    doc: dom.Document,
    host: Interval,
    at: u32,

    fn init(doc: dom.Document, node: Interval) Children {
        return .{ .doc = doc, .host = node, .at = @as(u32, node.first) + 1 };
    }
    fn next(c: *Children) Error!?Interval {
        if (c.at == c.host.end) return null;
        if (c.at > c.host.end or c.doc.nodes[c.at].parent != c.host.first) return error.UnprovedStepsOwner;
        const start: u16 = @intCast(c.at);
        c.at += 1;
        while (c.at < c.host.end) : (c.at += 1) {
            const p = c.doc.nodes[c.at].parent orelse return error.UnprovedStepsOwner;
            if (p == c.host.first) break;
            if (p < start or p >= c.at) return error.UnprovedStepsOwner;
        }
        return .{ .first = start, .end = c.at };
    }
    fn tag(c: *Children, name: []const u8) Error!Interval {
        const n = try c.next() orelse return error.UnprovedStepsOwner;
        const node = c.doc.nodes[n.first];
        if (node.kind != .element or !dom.eq(node.value, name)) return error.UnprovedStepsOwner;
        return n;
    }
    fn text(c: *Children) Error!u16 {
        const n = try c.next() orelse return error.UnprovedStepsOwner;
        if (c.doc.nodes[n.first].kind != .text or n.end != @as(u32, n.first) + 1)
            return error.UnprovedStepsOwner;
        return n.first;
    }
    fn done(c: *const Children) Error!void {
        if (c.at != c.host.end) return error.UnprovedStepsOwner;
    }
};

fn triplet(root: *Children) Error!Triplet {
    const d = root.doc;
    const badge_wrap = try root.tag("div");
    var wrap = Children.init(d, badge_wrap);
    const b = try wrap.tag("div");
    try wrap.done();
    var badge = Children.init(d, b);
    var carrier = Children.init(d, try badge.tag("div"));
    const stripe = try carrier.tag("div");
    if (stripe.end != @as(u32, stripe.first) + 1) return error.UnprovedStepsOwner;
    try carrier.done();
    const l = try badge.tag("div");
    try badge.done();
    var label = Children.init(d, l);
    const label_text = try label.text();
    try label.done();

    const desc = try root.tag("div");
    var description = Children.init(d, desc);
    const heading = try description.tag("h4");
    var prose = Children.init(d, try description.tag("div"));
    const paragraph = try prose.tag("p");
    try prose.done();
    try description.done();

    const code_wrap = try root.tag("div");
    var code_children = Children.init(d, code_wrap);
    var outer = Children.init(d, try code_children.tag("div"));
    const shell = try outer.tag("div");
    var shell_children = Children.init(d, shell);
    var header = Children.init(d, try shell_children.tag("div"));
    const header_title = try header.tag("div");
    var title = Children.init(d, header_title);
    _ = try title.text();
    try title.done();
    const copy = try header.tag("button");
    var button = Children.init(d, copy);
    var icon_wrap = Children.init(d, try button.tag("div"));
    var svg: [2]Interval = undefined;
    for (&svg) |*icon| {
        icon.* = try icon_wrap.tag("svg");
        var paths = Children.init(d, icon.*);
        const path = try paths.tag("path");
        if (path.end != @as(u32, path.first) + 1) return error.UnprovedStepsOwner;
        try paths.done();
    }
    try icon_wrap.done();
    try button.done();
    try header.done();
    var scroll_wrapper = Children.init(d, try shell_children.tag("div"));
    const port = try scroll_wrapper.tag("pre");
    var port_children = Children.init(d, port);
    const code = try port_children.tag("code");
    var rows = Children.init(d, code);
    var lines: u16 = 0;
    var tokens: u16 = 0;
    var empty: u16 = 0;
    while (rows.at < code.end) {
        const line = try rows.tag("span");
        var line_children = Children.init(d, line);
        lines += 1;
        if (line_children.at == line.end) empty += 1;
        while (line_children.at < line.end) {
            const token = try line_children.tag("span");
            var content = Children.init(d, token);
            _ = try content.text();
            try content.done();
            tokens += 1;
        }
    }
    if (lines == 0) return error.UnprovedStepsOwner;
    try port_children.done();
    try scroll_wrapper.done();
    try shell_children.done();
    try outer.done();
    try code_children.done();
    return .{
        .badge_wrap = badge_wrap,
        .badge = b.first,
        .stripe = stripe.first,
        .label = l.first,
        .label_text = label_text,
        .description = desc,
        .heading = heading,
        .paragraph = paragraph,
        .code_wrap = code_wrap,
        .shell = shell.first,
        .copy = copy,
        .copy_svg = svg,
        .port = port.first,
        .code = code,
        .lines = lines,
        .tokens = tokens,
        .empty_lines = empty,
    };
}

/// The caller identifies the computed Grid containing this roster. A match is
/// structural only: it never implies CSS, control, clip, text or paint support.
pub fn collect(doc: dom.Document, owner: u16) Error!Roster {
    if (owner >= doc.nodes.len or doc.nodes[owner].kind != .element or !dom.eq(doc.nodes[owner].value, "div"))
        return error.UnprovedStepsOwner;
    var end = @as(u32, owner) + 1;
    while (end < doc.nodes.len) : (end += 1) {
        const p = doc.nodes[end].parent orelse break;
        if (p < owner) break;
        if (p >= end) return error.UnprovedStepsOwner;
    }
    var result: Roster = .{ .owner = .{ .first = owner, .end = end }, .triplets = undefined, .len = 0 };
    var root = Children.init(doc, result.owner);
    while (root.at < end) {
        if (result.len == result.triplets.len) return error.UnprovedStepsOwner;
        result.triplets[result.len] = try triplet(&root);
        result.len += 1;
    }
    if (result.len == 0) return error.UnprovedStepsOwner;
    return result;
}

pub const BadgeMeasurement = struct {
    badge: u16,
    label: u16,
    /// Already computed non-stretched badge border-box, via its own style.
    border_box_64: u32,
    centered_content_64: u32,
    glyph_run_64: u32,
};

/// Receipt deliberately distinguishes measured text, styled badge and Grid
/// allocation. It cannot use the stretched wrapper's snapped width.
pub fn autoContribution(roster: *const Roster, measured: []const BadgeMeasurement) Error!u32 {
    if (roster.len == 0 or roster.len > roster.triplets.len or roster.len != measured.len)
        return error.MissingBadgeMeasurement;
    var max: u32 = 0;
    for (roster.triplets[0..roster.len], measured) |owner, m| {
        if (m.badge != owner.badge or m.label != owner.label or m.glyph_run_64 == 0 or m.glyph_run_64 > m.centered_content_64 or
            m.centered_content_64 > m.border_box_64 or m.border_box_64 > 32768 * 64)
            return error.MissingBadgeMeasurement;
        max = @max(max, m.border_box_64);
    }
    return max;
}
