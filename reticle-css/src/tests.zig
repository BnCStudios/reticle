comptime {
    _ = @import("parser_tests.zig");
    _ = @import("selector_tests.zig");
    _ = @import("media_query_tests.zig");
    _ = @import("value_tests.zig");
    _ = @import("shorthand_tests.zig");
    _ = @import("computed_tests.zig");
    _ = @import("cascade_tests.zig");
    _ = @import("attribute_hints_tests.zig");
    _ = @import("generated_content_tests.zig");
    _ = @import("robustness_tests.zig");
    _ = @import("syntax_tests.zig");
    _ = @import("custom_property_tests.zig");
    _ = @import("color_tests.zig");
    _ = @import("style_set_tests.zig");
    _ = @import("specified/tests.zig");
    _ = @import("cssom/tests.zig");
}
