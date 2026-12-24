const html_mod = @import("html");
const layout_mod = @import("layout");
const dom_rt = @import("dom_runtime");
const render_mod = @import("render");
const a11y = @import("a11y.zig");
const session = @import("session.zig");
const page_domain = @import("page_domain.zig");
const field_state = @import("field_state.zig");

const DevToolsSession = session.DevToolsSession;
const serializeDocumentHtml = page_domain.serializeDocumentHtml;

fn findDomByElemOrd(
    doc: *const dom_rt.Dom,
    cur: dom_rt.NodeId,
    target_ord: usize,
    cur_ord: *usize,
    depth: usize,
) ?dom_rt.NodeId {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(cur) orelse return null;
    if (n.kind == .element) {
        if (cur_ord.* == target_ord) return cur;
        cur_ord.* += 1;
    }
    var ch = n.first_child;
    while (ch != dom_rt.none) : (ch = doc.nodes.items[ch].next_sibling) {
        if (findDomByElemOrd(doc, ch, target_ord, cur_ord, depth + 1)) |found| return found;
    }
    return null;
}

const LiveNodes = struct {
    sess: *const DevToolsSession,
    page: *const render_mod.PageContext,

    pub fn of(self: LiveNodes, id: html_mod.tree.NodeId) ?dom_rt.NodeId {
        return mapRenderDomToLiveDom(self.sess, self.page, id);
    }
};

fn showFieldState(self: *DevToolsSession, page: *render_mod.PageContext) !void {
    try field_state.apply(&self.doc, page, LiveNodes{ .sess = self, .page = page });
    self.cached_text_state = self.doc.text_state_generation;
}

pub fn ensureLayout(self: *DevToolsSession) !*render_mod.PageContext {
    if (self.cached_page != null and
        self.cached_generation == self.doc.generation and
        self.cached_vp_w == self.viewport_width and
        self.cached_vp_h == self.viewport_height)
    {
        const page = &self.cached_page.?;
        if (self.cached_text_state != self.doc.text_state_generation) try showFieldState(self, page);
        return page;
    }

    const html = try serializeDocumentHtml(self);
    defer self.allocator.free(html);

    var page = try render_mod.buildPage(self.allocator, html, .{
        .viewport_width = self.viewport_width,
        .viewport_height = self.viewport_height,
    });
    errdefer page.deinit();
    try showFieldState(self, &page);

    if (self.cached_page) |*old| old.deinit();
    self.cached_page = page;
    self.cached_generation = self.doc.generation;
    self.cached_vp_w = self.viewport_width;
    self.cached_vp_h = self.viewport_height;
    return &self.cached_page.?;
}

pub fn findLayoutNodeForDom(self: *const DevToolsSession, page: *const render_mod.PageContext, dom_id: dom_rt.NodeId) ?layout_mod.NodeId {
    if (self.doc.getAttribute(dom_id, "id")) |elem_id| {
        if (elem_id.len > 0) {
            if (page.findLayoutNodeById(elem_id)) |li| return li;
        }
    }
    const target_ord = a11y.elementOrderIndex(&self.doc, dom_id) orelse return null;
    var seen_ord: usize = 0;
    for (page.doc.nodes.items, 0..) |pn, p_dom_idx| {
        if (pn.kind != .element) continue;
        if (seen_ord == target_ord) {
            const p_dom_id: u32 = @intCast(p_dom_idx);
            for (page.layout_to_dom.items, 0..) |mapped_dom, li| {
                if (mapped_dom == p_dom_id) return @intCast(li);
            }
            return null;
        }
        seen_ord += 1;
    }
    return null;
}

pub fn mapRenderDomToLiveDom(self: *const DevToolsSession, page: *const render_mod.PageContext, render_dom_id: html_mod.tree.NodeId) ?dom_rt.NodeId {
    if (render_dom_id == html_mod.tree.none or render_dom_id >= page.doc.nodes.items.len) return null;
    var elem_id = render_dom_id;
    if (page.doc.get(elem_id).kind != .element) {
        elem_id = page.doc.get(elem_id).parent;
    }
    if (elem_id == html_mod.tree.none or elem_id >= page.doc.nodes.items.len) return null;

    if (page.doc.getAttr(elem_id, "id")) |id_val| {
        if (id_val.len > 0) {
            if (self.doc.getElementById(id_val)) |live_id| return live_id;
        }
    }

    // Fallback: match by nth element order.
    var target_ord: usize = 0;
    for (page.doc.nodes.items, 0..) |pn, idx| {
        if (pn.kind != .element) continue;
        if (idx == elem_id) break;
        target_ord += 1;
    }
    var cur_ord: usize = 0;
    return findDomByElemOrd(&self.doc, self.doc.root, target_ord, &cur_ord, 0);
}
