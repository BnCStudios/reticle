const std = @import("std");
const engine_mod = @import("../engine.zig");
const state_mod = @import("state.zig");
const styleInput = @import("style.zig").styleInput;

const BrowserEngine = engine_mod.BrowserEngine;
const RevisionKey = state_mod.RevisionKey;

/// Identifies the loaded document; every navigation or reload changes it.
pub fn documentId(self: *const BrowserEngine) u64 {
    return self.state.current_doc_id;
}

fn framesOf(page: *state_mod.EngineState) !u64 {
    var hash: std.hash.Wyhash = .init(0);
    for (page.bridge.shared.bridges.items) |bridge| {
        const st: *state_mod.EngineState = .of(bridge);
        if (st.dom.is_closed or st.isPage()) continue;
        var window: BrowserEngine = .{ .state = st };
        _ = try styleInput(&window);
        std.hash.autoHash(&hash, .{ st.current_doc_id, st.dom.generation, st.dom.text_state_generation, st.element_scroll_generation, @as(u32, @bitCast(st.scroll_x)), @as(u32, @bitCast(st.scroll_y)) });
    }
    return hash.final();
}

/// Revision of the displayed page within the current document. It changes whenever the URL,
/// DOM, form state, focus, scroll position, viewport, or color scheme changed since the last call, or
/// one of the first five of the document in a frame.
pub fn documentRevision(self: *BrowserEngine) !u64 {
    const st = self.state;
    // What script did to style sheets is not in the document before.
    _ = try styleInput(self);
    const frames = try framesOf(st);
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
        .medium = st.options.medium,
        .background = st.options.background,
        .frames = frames,
    };
    if (st.revision_key == null or !std.meta.eql(st.revision_key.?, key)) {
        st.revision += 1;
        st.revision_key = key;
    }
    return st.revision;
}
