//! What `<iframe>` elements show. The caller has the document of a frame, which is a picture here.

const std = @import("std");
const html_mod = @import("html");
const page_images = @import("page_images.zig");
const page_mod = @import("page.zig");

/// Gives the boxes of `<iframe>` elements the pictures of what is in the frames.
pub fn add(page: *page_mod.PageContext, options: page_mod.RenderOptions) page_mod.RenderError!void {
    const pictures = options.pictures orelse return;
    for (page.layout_to_dom.items, 0..) |dom_id, i| {
        if (dom_id == html_mod.tree.none or !std.mem.eql(u8, page.doc.get(dom_id).tag, "iframe")) continue;
        const found = pictures.of(&page.doc, dom_id);
        if (found != .item) continue;
        if (try page_images.addPicture(page, options, found.item, null, null)) |image| {
            page.tree.nodes.items[i].image_id = image.id;
            // A frame is painted at the size of its box. Its placeholder
            // has no intrinsic size for object-fit or object-position.
            page.node_extras.items[i].object_fit = .fill;
            page.node_extras.items[i].object_position = .center;
        }
    }
}
