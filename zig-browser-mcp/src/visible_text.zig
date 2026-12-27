//! The text of a page as a person sees it: without scripts, styles and what is not displayed, with
//! white space collapsed and one line for each block.

const std = @import("std");
const dom_runtime = @import("dom_runtime");
const engine_mod = @import("engine");

const Allocator = std.mem.Allocator;
const NodeId = dom_runtime.NodeId;
const none = dom_runtime.none;

/// The caller frees the result.
pub fn of(allocator: Allocator, engine: *engine_mod.BrowserEngine, node: NodeId) ![]u8 {
    const page = try engine.ensureLayout();
    var writer: Writer = .{ .allocator = allocator };
    errdefer writer.out.deinit(allocator);
    try walk(engine.dom(), page, node, &writer, false, 0);
    return writer.out.toOwnedSlice(allocator);
}

fn walk(doc: *const dom_runtime.Dom, page: anytype, id: NodeId, writer: *Writer, shown: bool, depth: usize) Allocator.Error!void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.get(id) orelse return;
    switch (n.kind) {
        .text => if (shown) try writer.text(n.text),
        .element => {
            // Fields have boxes too, but what they hold is for `page.observe`.
            for ([_][]const u8{ "script", "style", "template", "noscript", "textarea", "select" }) |tag| if (std.mem.eql(u8, n.tag, tag)) return;
            if (std.mem.eql(u8, n.tag, "br")) return writer.breakLine();
            const box = if (page.boxes.get(id)) |at| &page.tree.nodes.items[at].style else null;
            const gap: Gap = if (box) |style| switch (style.display) {
                .none => return,
                .inline_flow, .inline_block => .none,
                .table_cell => .space,
                else => .line,
            } else .none;
            writer.leave(gap);
            const is_shown = box != null and box.?.visible;
            try walkChildren(doc, page, n.first_child, writer, is_shown, depth);
            writer.leave(gap);
        },
        else => try walkChildren(doc, page, n.first_child, writer, shown, depth),
    }
}

fn walkChildren(doc: *const dom_runtime.Dom, page: anytype, first: NodeId, writer: *Writer, shown: bool, depth: usize) Allocator.Error!void {
    var child = first;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) try walk(doc, page, child, writer, shown, depth + 1);
}

const Gap = enum { none, space, line };

const Writer = struct {
    allocator: Allocator,
    out: std.ArrayList(u8) = .empty,
    /// What stands between the text so far and whatever comes next.
    gap: Gap = .none,

    fn leave(w: *Writer, gap: Gap) void {
        if (@backingInt(gap) > @backingInt(w.gap)) w.gap = gap;
    }

    fn breakLine(w: *Writer) void {
        w.gap = .line;
    }

    fn text(w: *Writer, bytes: []const u8) !void {
        for (bytes) |c| {
            if (std.ascii.isWhitespace(c)) {
                w.leave(.space);
                continue;
            }
            if (w.out.items.len > 0) switch (w.gap) {
                .none => {},
                .space => try w.out.append(w.allocator, ' '),
                .line => try w.out.append(w.allocator, '\n'),
            };
            w.gap = .none;
            try w.out.append(w.allocator, c);
        }
    }
};

test "text as it is seen" {
    const testing = std.testing;
    var engine: engine_mod.BrowserEngine = try .init(testing.allocator, .{ .viewport_width = 400, .viewport_height = 300 });
    defer engine.deinit();
    try engine.navigateHtml("https://a.example/",
        \\<!doctype html><title>T</title><style>.x { display: none }</style><body>
        \\<h1>Big   <b>news</b></h1><script>var secret = 1;</script><p class="x">not <i>displayed</i></p><p style="visibility: hidden">unseen <span style="visibility: visible">seen</span></p>
        \\<ul><li>one<li>t<em>w</em>o</ul>a<br>b<table><tr><td>c<td>d</table><textarea>field</textarea><select><option>choice</select></body>
    );
    const all = try of(testing.allocator, &engine, engine.dom().root);
    defer testing.allocator.free(all);
    try testing.expectEqualStrings("Big news\nseen\none\ntwo\na\nb\nc d", all);
}
