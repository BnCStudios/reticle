const std = @import("std");
const css = @import("css_v2");

const testing = std.testing;

test "bounds and malformed input: zero panics, zero leaks" {
    const limits = css.Limits{
        .max_input_bytes = 64,
        .max_tokens = 12,
    };
    const big = "a { color: red; } a { color: red; } a { color: red; } a { color: red; }";
    try testing.expectError(error.InputTooLarge, css.parser.parseStylesheet(testing.allocator, big, limits));

    const many_toks = "a b c d e f g h i j k l m n o p";
    try testing.expectError(error.TokenLimitExceeded, css.parser.parseStylesheet(testing.allocator, many_toks, .{
        .max_input_bytes = 1024,
        .max_tokens = 8,
    }));

    const malformed =
        \\/* unterminated comment
        \\div { color: "unclosed string
        \\}}} {{{ @unknown { [ { (
    ;
    var sheet = try css.parser.parseStylesheet(testing.allocator, malformed, .{});
    defer sheet.deinit();
}

test "oom: zero leaks on allocation failure across parser, selectors, and cascade" {
    const OomCtx = struct {
        fn run(allocator: std.mem.Allocator) !void {
            const src =
                \\:root { --pad: 12px; }
                \\@supports (display: grid) {
                \\  :is(h1, h2, .lead) { display: grid; width: calc(100% - 20px); }
                \\  :where(h2) { color: blue; }
                \\}
            ;
            var sheet = try css.parser.parseStylesheet(allocator, src, .{});
            defer sheet.deinit();

            const elems = [_]css.Element{
                .{ .tag = "html" },
                .{ .tag = "h2", .classes = &.{"lead"}, .parent = 0 },
            };
            const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet, .origin = .author }};
            const inlines = [_]?[]const u8{ null, null };

            const styles = try css.cascade.computeStylesForTree(allocator, &elems, &sources, &inlines, .{}, .{});
            defer {
                for (styles) |*s| s.deinit();
                allocator.free(styles);
            }
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, OomCtx.run, .{});
}

fn oomCssFullPipelineWorkload(allocator: std.mem.Allocator) anyerror!void {
    const src =
        \\:root { --accent: #2563eb; }
        \\@media (400px <= width <= 1280px) and (prefers-color-scheme: dark) {
        \\  ul > li:nth-child(2n+1 of .active):not(.disabled) {
        \\    inset: 4px 8px;
        \\    border-radius: 6px / 3px;
        \\    flex: initial;
        \\    color: var(--accent, #000000);
        \\    width: calc(50% - 10px);
        \\  }
        \\}
    ;
    var sheet = try css.parser.parseStylesheet(allocator, src, .{});
    defer sheet.deinit();

    const elems = [_]css.Element{
        .{ .tag = "ul", .parent = null },
        .{ .tag = "li", .parent = 0, .prev_sibling = null, .next_sibling = 2, .classes = &.{"active"} },
        .{ .tag = "li", .parent = 0, .prev_sibling = 1, .next_sibling = null, .classes = &.{ "active", "disabled" } },
    };
    const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};
    const inlines = [_]?[]const u8{ null, "left: 12px;", null };

    const styles = try css.cascade.computeStylesForTree(
        allocator,
        &elems,
        &sources,
        &inlines,
        .{ .viewport_width = 800, .viewport_height = 600, .color_scheme = .dark },
        .{},
    );
    defer {
        for (styles) |*st| st.deinit();
        allocator.free(styles);
    }
}

test "FailingAllocator OOM sweep across stylesheet parse, selectors, media queries, and cascade" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomCssFullPipelineWorkload, .{});
}
