//! Shows the selection, the caret and the scrolling of text fields on a laid out page.

const std = @import("std");
const dom_rt = @import("dom_runtime");
const render = @import("render");
const input_targets = @import("input_targets.zig");

const text_edit = dom_rt.text_edit;

/// `live.of` gives the live element of an element on the page.
pub fn apply(doc: *dom_rt.Dom, page: *render.PageContext, live: anytype) !void {
    const active = doc.activeElement();
    page.edit = null;
    for (page.fields.items) |*field| {
        const id = live.of(field.dom) orelse continue;
        const text = &(doc.getMut(id) orelse continue).form_state.text;
        const view = render.FieldView{ .page = page, .field = field };
        field.buttons_shown = (active == id or doc.hover_field == id) and input_targets.isTextEditable(doc, id) and
            (field.buttons == .arrows or !field.is_placeholder);
        if (active == id) {
            const value = try dom_rt.forms.getText(doc, doc.allocator, id);
            defer doc.allocator.free(value);
            const selection = text_edit.selectionIn(doc, id, value).whole(value);
            const focus: render.FieldPosition = .{ .offset = selection.focus(), .upstream = selection.upstream };
            page.edit = .{
                .field = field.dom,
                .start = selection.start,
                .end = selection.end,
                .caret = if (selection.isEmpty() and input_targets.isTextEditable(doc, id)) focus else null,
            };
            if (text.reveal) text.scroll = view.scrollToShow(text.scroll, focus);
        }
        text.reveal = false;
        const before = text.scroll_told;
        text.scroll = view.setScroll(text.scroll);
        text.scroll_told = text.scroll;
        if (!std.meta.eql(before, text.scroll)) try text_edit.announce(doc, id, .scroll, .none);
    }
    if (page.fields.items.len > 0) try page.rebuildRenderList();
}
