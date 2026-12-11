const std = @import("std");

pub const max_steps: usize = 6;
pub const max_desc_runs: usize = 16;
pub const max_code_lines: usize = 16;
pub const max_line_tokens: usize = 16;

pub const NodeKind = enum { element, text };

pub const Node = struct {
    kind: NodeKind,
    parent: ?u16,
    value: []const u8,
};

pub const RunKind = enum { text, link, code, emphasis };

pub const DescRun = struct {
    kind: RunKind = .text,
    element: ?u16 = null,
    text_node: u16 = 0,
};

pub const CodeToken = struct {
    span: u16 = 0,
    text_node: u16 = 0,
};

pub const CodeLine = struct {
    span: u16 = 0,
    token_count: u8 = 0,
    tokens: [max_line_tokens]CodeToken = @splat(.{}),
};

pub const Step = struct {
    badge_item: u16 = 0,
    badge_grid: u16 = 0,
    badge_mask_cell: u16 = 0,
    badge_mask_strip: u16 = 0,
    badge_label_cell: u16 = 0,
    badge_text: u16 = 0,

    desc_item: u16 = 0,
    heading: u16 = 0,
    heading_text: u16 = 0,
    prose: u16 = 0,
    paragraph: u16 = 0,
    anchor: ?u16 = null,
    run_count: u8 = 0,
    runs: [max_desc_runs]DescRun = @splat(.{}),

    code_item: u16 = 0,
    code_outer: u16 = 0,
    code_shell: u16 = 0,
    code_header_wrap: u16 = 0,
    code_header: u16 = 0,
    code_header_text: u16 = 0,
    code_copy_button: ?u16 = null,
    code_body_wrap: u16 = 0,
    code_pre: u16 = 0,
    code_elem: u16 = 0,
    line_count: u8 = 0,
    lines: [max_code_lines]CodeLine = @splat(.{}),
};

pub const Collection = struct {
    grid_node: u16 = 0,
    step_count: u8 = 0,
    steps: [max_steps]Step = @splat(.{}),
    subtree_end: usize = 0,
};

pub const Error = error{
    InvalidGrid,
    UnexpectedMarkup,
    CapacityExceeded,
    IncompleteStep,
};

fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

fn isSpaceOnly(bytes: []const u8) bool {
    for (bytes) |ch| {
        if (ch != ' ' and ch != '\t' and ch != '\r' and ch != '\n' and ch != '\x0c') return false;
    }
    return true;
}

fn isDescendant(nodes: []const Node, idx: usize, ancestor: u16) bool {
    var cur = nodes[idx].parent;
    var hops: usize = 0;
    while (cur) |p| : (hops += 1) {
        if (p == ancestor) return true;
        if (hops >= 128 or p >= idx) return false;
        cur = nodes[p].parent;
    }
    return false;
}

fn subtreeEnd(nodes: []const Node, root: u16) usize {
    var i: usize = @as(usize, root) + 1;
    while (i < nodes.len) : (i += 1) {
        if (!isDescendant(nodes, i, root)) break;
    }
    return i;
}

fn collectDirectElements(nodes: []const Node, parent: u16, end: usize, out: []u16) Error!usize {
    var count: usize = 0;
    var i: usize = @as(usize, parent) + 1;
    while (i < end) : (i += 1) {
        if (nodes[i].parent != parent) continue;
        if (nodes[i].kind == .text) {
            if (!isSpaceOnly(nodes[i].value)) return error.UnexpectedMarkup;
            continue;
        }
        if (count >= out.len) return error.CapacityExceeded;
        out[count] = @intCast(i);
        count += 1;
    }
    return count;
}

fn singleTextChild(nodes: []const Node, parent: u16) Error!u16 {
    const end = subtreeEnd(nodes, parent);
    var found: ?u16 = null;
    var i: usize = @as(usize, parent) + 1;
    while (i < end) : (i += 1) {
        if (nodes[i].parent != parent or nodes[i].kind != .text) return error.UnexpectedMarkup;
        if (found != null or nodes[i].value.len == 0) return error.UnexpectedMarkup;
        found = @intCast(i);
    }
    return found orelse error.IncompleteStep;
}

fn verifyCopyButton(nodes: []const Node, button: u16) Error!void {
    const end = subtreeEnd(nodes, button);
    var i: usize = @as(usize, button) + 1;
    while (i < end) : (i += 1) {
        const n = nodes[i];
        if (n.kind == .text) {
            if (!isSpaceOnly(n.value)) return error.UnexpectedMarkup;
            continue;
        }
        if (!eq(n.value, "div") and !eq(n.value, "svg") and !eq(n.value, "path") and !eq(n.value, "rect")) {
            return error.UnexpectedMarkup;
        }
    }
}

fn collectBadge(nodes: []const Node, item: u16, step: *Step) Error!void {
    if (!eq(nodes[item].value, "div")) return error.UnexpectedMarkup;
    const item_end = subtreeEnd(nodes, item);
    var c1: [2]u16 = undefined;
    if ((try collectDirectElements(nodes, item, item_end, &c1)) != 1) return error.UnexpectedMarkup;
    const grid = c1[0];
    if (!eq(nodes[grid].value, "div")) return error.UnexpectedMarkup;
    const grid_end = subtreeEnd(nodes, grid);
    var cells: [3]u16 = undefined;
    if ((try collectDirectElements(nodes, grid, grid_end, &cells)) != 2) return error.UnexpectedMarkup;
    const mask_cell = cells[0];
    const label_cell = cells[1];
    if (!eq(nodes[mask_cell].value, "div") or !eq(nodes[label_cell].value, "div")) return error.UnexpectedMarkup;
    var strips: [2]u16 = undefined;
    const mask_end = subtreeEnd(nodes, mask_cell);
    if ((try collectDirectElements(nodes, mask_cell, mask_end, &strips)) != 1) return error.UnexpectedMarkup;
    if (!eq(nodes[strips[0]].value, "div")) return error.UnexpectedMarkup;
    if (subtreeEnd(nodes, strips[0]) != @as(usize, strips[0]) + 1) return error.UnexpectedMarkup;
    const text_node = try singleTextChild(nodes, label_cell);
    step.badge_item = item;
    step.badge_grid = grid;
    step.badge_mask_cell = mask_cell;
    step.badge_mask_strip = strips[0];
    step.badge_label_cell = label_cell;
    step.badge_text = text_node;
}

fn collectDescription(nodes: []const Node, item: u16, step: *Step) Error!void {
    if (!eq(nodes[item].value, "div")) return error.UnexpectedMarkup;
    const item_end = subtreeEnd(nodes, item);
    var kids: [3]u16 = undefined;
    if ((try collectDirectElements(nodes, item, item_end, &kids)) != 2) return error.UnexpectedMarkup;
    const heading = kids[0];
    const prose = kids[1];
    if (!eq(nodes[heading].value, "h4") or !eq(nodes[prose].value, "div")) return error.UnexpectedMarkup;
    const heading_text = try singleTextChild(nodes, heading);
    const prose_end = subtreeEnd(nodes, prose);
    var paras: [2]u16 = undefined;
    if ((try collectDirectElements(nodes, prose, prose_end, &paras)) != 1) return error.UnexpectedMarkup;
    const para = paras[0];
    if (!eq(nodes[para].value, "p")) return error.UnexpectedMarkup;
    const para_end = subtreeEnd(nodes, para);
    var run_count: u8 = 0;
    var anchor: ?u16 = null;
    var i: usize = @as(usize, para) + 1;
    while (i < para_end) : (i += 1) {
        if (nodes[i].parent != para) continue;
        if (run_count >= max_desc_runs) return error.CapacityExceeded;
        if (nodes[i].kind == .text) {
            if (nodes[i].value.len == 0) return error.UnexpectedMarkup;
            step.runs[run_count] = .{ .kind = .text, .element = null, .text_node = @intCast(i) };
            run_count += 1;
            continue;
        }
        const elem: u16 = @intCast(i);
        const kind: RunKind = if (eq(nodes[i].value, "a")) blk: {
            if (anchor != null) return error.UnexpectedMarkup;
            anchor = elem;
            break :blk .link;
        } else if (eq(nodes[i].value, "code"))
            .code
        else if (eq(nodes[i].value, "em"))
            .emphasis
        else
            return error.UnexpectedMarkup;
        const inner_text = try singleTextChild(nodes, elem);
        step.runs[run_count] = .{ .kind = kind, .element = elem, .text_node = inner_text };
        run_count += 1;
    }
    if (run_count == 0) return error.IncompleteStep;
    step.desc_item = item;
    step.heading = heading;
    step.heading_text = heading_text;
    step.prose = prose;
    step.paragraph = para;
    step.anchor = anchor;
    step.run_count = run_count;
}

fn collectCode(nodes: []const Node, item: u16, step: *Step) Error!void {
    if (!eq(nodes[item].value, "div")) return error.UnexpectedMarkup;
    var c1: [2]u16 = undefined;
    if ((try collectDirectElements(nodes, item, subtreeEnd(nodes, item), &c1)) != 1) return error.UnexpectedMarkup;
    const outer = c1[0];
    if (!eq(nodes[outer].value, "div")) return error.UnexpectedMarkup;
    var c2: [2]u16 = undefined;
    if ((try collectDirectElements(nodes, outer, subtreeEnd(nodes, outer), &c2)) != 1) return error.UnexpectedMarkup;
    const shell = c2[0];
    if (!eq(nodes[shell].value, "div")) return error.UnexpectedMarkup;
    var shell_kids: [3]u16 = undefined;
    if ((try collectDirectElements(nodes, shell, subtreeEnd(nodes, shell), &shell_kids)) != 2) return error.UnexpectedMarkup;
    const header_wrap = shell_kids[0];
    const body_wrap = shell_kids[1];
    if (!eq(nodes[header_wrap].value, "div") or !eq(nodes[body_wrap].value, "div")) return error.UnexpectedMarkup;
    var hdr_kids: [3]u16 = undefined;
    const hdr_count = try collectDirectElements(nodes, header_wrap, subtreeEnd(nodes, header_wrap), &hdr_kids);
    if (hdr_count != 1 and hdr_count != 2) return error.UnexpectedMarkup;
    const header = hdr_kids[0];
    if (!eq(nodes[header].value, "div")) return error.UnexpectedMarkup;
    const header_text = try singleTextChild(nodes, header);
    var copy_btn: ?u16 = null;
    if (hdr_count == 2) {
        if (!eq(nodes[hdr_kids[1]].value, "button")) return error.UnexpectedMarkup;
        try verifyCopyButton(nodes, hdr_kids[1]);
        copy_btn = hdr_kids[1];
    }
    var body_kids: [2]u16 = undefined;
    if ((try collectDirectElements(nodes, body_wrap, subtreeEnd(nodes, body_wrap), &body_kids)) != 1) return error.UnexpectedMarkup;
    const pre = body_kids[0];
    if (!eq(nodes[pre].value, "pre")) return error.UnexpectedMarkup;
    var pre_kids: [2]u16 = undefined;
    if ((try collectDirectElements(nodes, pre, subtreeEnd(nodes, pre), &pre_kids)) != 1) return error.UnexpectedMarkup;
    const code_elem = pre_kids[0];
    if (!eq(nodes[code_elem].value, "code")) return error.UnexpectedMarkup;
    var line_nodes: [max_code_lines + 1]u16 = undefined;
    const code_end = subtreeEnd(nodes, code_elem);
    var line_count: usize = 0;
    var i: usize = @as(usize, code_elem) + 1;
    while (i < code_end) : (i += 1) {
        if (nodes[i].parent != code_elem) continue;
        if (nodes[i].kind == .text) {
            if (!isSpaceOnly(nodes[i].value)) return error.UnexpectedMarkup;
            continue;
        }
        if (!eq(nodes[i].value, "span")) return error.UnexpectedMarkup;
        if (line_count >= max_code_lines) return error.CapacityExceeded;
        line_nodes[line_count] = @intCast(i);
        line_count += 1;
    }
    if (line_count == 0) return error.IncompleteStep;
    for (line_nodes[0..line_count], 0..) |line_span, li| {
        const line_end = subtreeEnd(nodes, line_span);
        var tok_count: u8 = 0;
        var j: usize = @as(usize, line_span) + 1;
        while (j < line_end) : (j += 1) {
            if (nodes[j].parent != line_span) continue;
            if (nodes[j].kind != .element or !eq(nodes[j].value, "span")) return error.UnexpectedMarkup;
            if (tok_count >= max_line_tokens) return error.CapacityExceeded;
            const tok_span: u16 = @intCast(j);
            const tok_text = try singleTextChild(nodes, tok_span);
            step.lines[li].tokens[tok_count] = .{ .span = tok_span, .text_node = tok_text };
            tok_count += 1;
        }
        step.lines[li].span = line_span;
        step.lines[li].token_count = tok_count;
    }
    step.code_item = item;
    step.code_outer = outer;
    step.code_shell = shell;
    step.code_header_wrap = header_wrap;
    step.code_header = header;
    step.code_header_text = header_text;
    step.code_copy_button = copy_btn;
    step.code_body_wrap = body_wrap;
    step.code_pre = pre;
    step.code_elem = code_elem;
    step.line_count = @intCast(line_count);
}

pub fn collect(nodes: []const Node, grid_index: usize) Error!Collection {
    if (grid_index >= nodes.len or nodes[grid_index].kind != .element or !eq(nodes[grid_index].value, "div")) {
        return error.InvalidGrid;
    }
    const grid_node: u16 = @intCast(grid_index);
    const end = subtreeEnd(nodes, grid_node);
    var children: [max_steps * 3 + 1]u16 = undefined;
    const child_count = try collectDirectElements(nodes, grid_node, end, &children);
    if (child_count == 0 or child_count % 3 != 0 or child_count > max_steps * 3) return error.IncompleteStep;
    var out: Collection = .{
        .grid_node = grid_node,
        .step_count = @intCast(child_count / 3),
        .subtree_end = end,
    };
    var s: usize = 0;
    while (s < out.step_count) : (s += 1) {
        try collectBadge(nodes, children[s * 3], &out.steps[s]);
        try collectDescription(nodes, children[s * 3 + 1], &out.steps[s]);
        try collectCode(nodes, children[s * 3 + 2], &out.steps[s]);
    }
    return out;
}

test "steps grid collector extracts badge, mixed prose runs, and shiki code lines and refuses malformed markup" {
    const valid = [_]Node{
        .{ .kind = .element, .parent = null, .value = "div" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 1, .value = "div" },
        .{ .kind = .element, .parent = 2, .value = "div" },
        .{ .kind = .element, .parent = 3, .value = "div" },
        .{ .kind = .element, .parent = 2, .value = "div" },
        .{ .kind = .text, .parent = 5, .value = "01" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 7, .value = "h4" },
        .{ .kind = .text, .parent = 8, .value = "Install" },
        .{ .kind = .element, .parent = 7, .value = "div" },
        .{ .kind = .element, .parent = 10, .value = "p" },
        .{ .kind = .text, .parent = 11, .value = "Run " },
        .{ .kind = .element, .parent = 11, .value = "code" },
        .{ .kind = .text, .parent = 13, .value = "npm" },
        .{ .kind = .element, .parent = 11, .value = "em" },
        .{ .kind = .text, .parent = 15, .value = "(now)" },
        .{ .kind = .element, .parent = 0, .value = "div" },
        .{ .kind = .element, .parent = 17, .value = "div" },
        .{ .kind = .element, .parent = 18, .value = "div" },
        .{ .kind = .element, .parent = 19, .value = "div" },
        .{ .kind = .element, .parent = 20, .value = "div" },
        .{ .kind = .text, .parent = 21, .value = "Terminal" },
        .{ .kind = .element, .parent = 20, .value = "button" },
        .{ .kind = .element, .parent = 23, .value = "div" },
        .{ .kind = .element, .parent = 24, .value = "svg" },
        .{ .kind = .element, .parent = 25, .value = "path" },
        .{ .kind = .element, .parent = 19, .value = "div" },
        .{ .kind = .element, .parent = 27, .value = "pre" },
        .{ .kind = .element, .parent = 28, .value = "code" },
        .{ .kind = .element, .parent = 29, .value = "span" },
        .{ .kind = .element, .parent = 30, .value = "span" },
        .{ .kind = .text, .parent = 31, .value = "npm" },
        .{ .kind = .element, .parent = 29, .value = "span" },
    };
    const c = try collect(&valid, 0);
    try std.testing.expectEqual(@as(u8, 1), c.step_count);
    try std.testing.expectEqual(@as(u16, 6), c.steps[0].badge_text);
    try std.testing.expectEqual(@as(u8, 3), c.steps[0].run_count);
    try std.testing.expectEqual(RunKind.code, c.steps[0].runs[1].kind);
    try std.testing.expectEqual(RunKind.emphasis, c.steps[0].runs[2].kind);
    try std.testing.expectEqual(@as(u8, 2), c.steps[0].line_count);
    try std.testing.expectEqual(@as(u8, 1), c.steps[0].lines[0].token_count);
    try std.testing.expectEqual(@as(u8, 0), c.steps[0].lines[1].token_count);

    var bad = valid;
    bad[15].value = "script";
    try std.testing.expectError(error.UnexpectedMarkup, collect(&bad, 0));

    try std.testing.expectError(error.IncompleteStep, collect(valid[0..17], 0));
}
