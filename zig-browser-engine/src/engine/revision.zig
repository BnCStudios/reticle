const std = @import("std");
const engine_mod = @import("../engine.zig");
const state_mod = @import("state.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const RevisionKey = state_mod.RevisionKey;

/// Identifies the loaded document; every navigation or reload changes it.
pub fn documentId(self: *const BrowserEngine) u64 {
    return self.state.current_doc_id;
}

/// Revision of the displayed page within the current document. It changes whenever the URL,
/// DOM, form state, focus, scroll position, viewport, or color scheme changed since the last call.
pub fn documentRevision(self: *BrowserEngine) !u64 {
    const st = self.state;
    var url_hash: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(st.current_url, &url_hash, .{});
    const key = RevisionKey{
        .url_hash = url_hash,
        .generation = st.dom.generation,
        .text_state = st.dom.text_state_generation,
        .element_scrolls = st.element_scroll_generation,
        .scroll_x = st.scroll_x,
        .scroll_y = st.scroll_y,
        .viewport_width = st.options.viewport_width,
        .viewport_height = st.options.viewport_height,
        .color_scheme = st.options.color_scheme,
        .reduced_motion = st.options.reduced_motion,
    };
    if (st.revision_key == null or !std.meta.eql(st.revision_key.?, key)) {
        st.revision += 1;
        st.revision_key = key;
    }
    return st.revision;
}
