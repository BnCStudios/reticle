comptime {
    _ = @import("tests/page.zig");
    _ = @import("tests/navigator.zig");
    _ = @import("tests/performance.zig");
    _ = @import("tests/profile.zig");
    _ = @import("tests/security.zig");
    _ = @import("tests/cdp.zig");
    _ = @import("tests/cdp_navigation.zig");
    _ = @import("tests/cdp_network.zig");
    _ = @import("tests/cdp_frames.zig");
    _ = @import("tests/cdp_worlds.zig");
    _ = @import("tests/cdp_accessibility.zig");
    _ = @import("tests/cdp_new_page.zig");
    _ = @import("tests/cdp_nodes.zig");
    _ = @import("tests/cdp_page_events.zig");
    _ = @import("tests/cdp_scripts.zig");
    _ = @import("tests/cdp_tasks.zig");
    _ = @import("tests/fetch.zig");
    _ = @import("tests/hosted_fetch.zig");
    _ = @import("tests/view_observers.zig");
    _ = @import("tests/frame_observers.zig");
    _ = @import("tests/window.zig");
    _ = @import("tests/box_metrics.zig");
    _ = @import("tests/numbers.zig");
    _ = @import("tests/observers.zig");
    _ = @import("tests/indexed_db.zig");
    _ = @import("tests/host_tasks.zig");
    _ = @import("tests/handlers.zig");
    _ = @import("tests/loads.zig");
    _ = @import("tests/page_files.zig");
    _ = @import("tests/redirects.zig");
    _ = @import("tests/rejections.zig");
    _ = @import("tests/scripts.zig");
    _ = @import("tests/script_trust.zig");
    _ = @import("tests/documents.zig");
    _ = @import("tests/xml_pages.zig");
    _ = @import("tests/costs.zig");
    _ = @import("tests/frame_pictures.zig");
}

// `zig build test -Dtest-filter=tests_dom` runs one of them.
test {
    _ = @import("tests_computed_style.zig");
    _ = @import("tests_cross_origin.zig");
    _ = @import("tests_csp.zig");
    _ = @import("tests_dispatch.zig");
    _ = @import("tests_document.zig");
    _ = @import("tests_dom.zig");
    _ = @import("tests_element_style.zig");
    _ = @import("tests_focus.zig");
    _ = @import("tests_frames.zig");
    _ = @import("tests_host_objects.zig");
    _ = @import("tests_input.zig");
    _ = @import("tests_memory.zig");
    _ = @import("tests_modern_dom_css.zig");
    _ = @import("tests_style_sheets.zig");
    _ = @import("tests_web_apis.zig");
}
