//! Computed values as scripts read them. The expected texts come from Chrome.

const std = @import("std");
const css = @import("css");

const testing = std.testing;
const media: css.MediaContext = .{ .viewport_width = 320, .viewport_height = 240 };

fn styleOf(inline_style: []const u8, parent: ?*const css.ComputedStyle) !css.ComputedStyle {
    const elements = [_]css.Element{.{ .tag = "div" }};
    return css.cascade.computeElementStyle(testing.allocator, &elements, 0, &.{}, inline_style, parent, media, .{});
}

fn expectIn(parent_style: []const u8, inline_style: []const u8, expected: []const [2][]const u8) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var parent = try styleOf(parent_style, null);
    defer parent.deinit();
    var style = try styleOf(inline_style, &parent);
    defer style.deinit();
    for (expected) |e| {
        const property = css.properties.find(e[0]) orelse {
            try testing.expectEqualStrings(e[1], try css.properties.computedValue(a, &style, e[0], media));
            continue;
        };
        const text = if (property.longhands.len > 0) blk: {
            const values = try a.alloc([]const u8, property.longhands.len);
            for (values, property.longhands) |*v, name| v.* = try css.properties.computedValue(a, &style, name, media);
            break :blk try css.properties.joinShorthand(a, &style, property, values);
        } else try css.properties.computedValue(a, &style, e[0], media);
        testing.expectEqualStrings(e[1], text) catch |err| {
            std.debug.print("{s} of '{s}'\n", .{ e[0], inline_style });
            return err;
        };
    }
}

fn expect(inline_style: []const u8, expected: []const [2][]const u8) !void {
    return expectIn("", inline_style, expected);
}

test "properties that nothing sets have their initial value" {
    try expect("", &.{
        .{ "display", "inline" },                     .{ "position", "static" },
        .{ "width", "auto" },                         .{ "min-width", "0px" },
        .{ "max-height", "none" },                    .{ "margin-left", "0px" },
        .{ "padding-top", "0px" },                    .{ "opacity", "1" },
        .{ "float", "none" },                         .{ "z-index", "auto" },
        .{ "visibility", "visible" },                 .{ "box-sizing", "content-box" },
        .{ "overflow-x", "visible" },                 .{ "color", "rgb(0, 0, 0)" },
        .{ "background-color", "rgba(0, 0, 0, 0)" },  .{ "border-top-width", "0px" },
        .{ "border-top-color", "rgb(0, 0, 0)" },      .{ "outline-width", "3px" },
        .{ "align-items", "normal" },                 .{ "align-self", "auto" },
        .{ "grid-row-start", "auto" },                .{ "grid-template-columns", "none" },
        .{ "font-size", "16px" },                     .{ "font-weight", "400" },
        .{ "line-height", "normal" },                 .{ "border-top-left-radius", "0px" },
        .{ "flex-basis", "auto" },                    .{ "flex-shrink", "1" },
        .{ "text-decoration-color", "rgb(0, 0, 0)" }, .{ "nonsense", "" },
    });
}

test "shorthands give every longhand a value and are read back in their shortest form" {
    try expect("border:solid", &.{
        .{ "border-top-width", "3px" },              .{ "border-left-color", "rgb(0, 0, 0)" },
        .{ "border", "3px solid rgb(0, 0, 0)" },     .{ "border-width", "3px" },
        .{ "border-top", "3px solid rgb(0, 0, 0)" },
    });
    try expect("border:thin dashed red;border-left:0", &.{
        .{ "border", "" },
        .{ "border-width", "1px 1px 1px 0px" },
        .{ "border-style", "dashed dashed dashed none" },
        .{ "border-color", "rgb(255, 0, 0) rgb(255, 0, 0) rgb(255, 0, 0) rgb(0, 0, 0)" },
        .{ "border-left", "0px none rgb(0, 0, 0)" },
    });
    try expect("border:1px solid red;border:2px solid nonsense", &.{.{ "border-top-width", "1px" }});
    try expect("overflow:hidden", &.{ .{ "overflow", "hidden" }, .{ "overflow-x", "hidden" }, .{ "overflow-y", "hidden" } });
    try expect("overflow-x:hidden", &.{ .{ "overflow", "hidden auto" }, .{ "overflow-y", "auto" } });
    try expect("overflow-x:clip", &.{.{ "overflow", "clip visible" }});
    try expect("margin:1px 2px 1px;padding:1px 2px 3px 2px", &.{ .{ "margin", "1px 2px" }, .{ "padding", "1px 2px 3px" } });
    try expect("gap:10px 5%", &.{ .{ "row-gap", "10px" }, .{ "column-gap", "5%" }, .{ "gap", "10px 5%" } });
    try expect("gap:normal 1px", &.{ .{ "row-gap", "normal" }, .{ "gap", "normal 1px" } });
    try expect("container:a b / size", &.{ .{ "container", "a b / size" }, .{ "container-type", "size" } });
    try expect("container:c", &.{ .{ "container", "c" }, .{ "container-type", "normal" } });
    try expect("flex:1", &.{ .{ "flex", "1 1 0%" }, .{ "flex-basis", "0%" } });
    try expect("flex-flow:column wrap", &.{ .{ "flex-direction", "column" }, .{ "flex-wrap", "wrap" } });
    try expect("grid-column:2 / 4;grid-row:span 2", &.{
        .{ "grid-column-start", "2" },             .{ "grid-column-end", "4" }, .{ "grid-row-start", "span 2" },
        .{ "grid-row-end", "auto" },               .{ "grid-column", "2 / 4" }, .{ "grid-row", "span 2" },
        .{ "grid-area", "span 2 / 2 / auto / 4" },
    });
    try expect("grid-template:\"a b\" 10px [x] \"c d\" / 1fr 2fr", &.{
        .{ "grid-template-rows", "10px [x] auto" }, .{ "grid-template-columns", "1fr 2fr" }, .{ "grid-template-areas", "\"a b\" \"c d\"" },
    });
    try expect("grid-template:[top] \"a b\" [mid] \"c .\" 3px [end] / auto", &.{.{ "grid-template-rows", "[top] auto [mid] 3px [end]" }});
    try expect("grid-template:\"a\" / repeat(2, 1fr)", &.{ .{ "grid-template-areas", "none" }, .{ "grid-template-columns", "none" } });
    try expect("grid-auto-flow:column;grid:auto-flow dense 10px / 1fr", &.{
        .{ "grid-auto-flow", "dense" }, .{ "grid-auto-rows", "10px" }, .{ "grid-template-columns", "1fr" }, .{ "grid-template-rows", "none" },
    });
    try expect("grid:none / auto-flow 20px", &.{ .{ "grid-auto-flow", "column" }, .{ "grid-auto-columns", "20px" }, .{ "grid-template-columns", "none" } });
    try expect("grid-area:foo", &.{ .{ "grid-area", "foo" }, .{ "grid-row-start", "foo" }, .{ "grid-column-end", "foo" } });
    try expect("grid-area:1/2/3/4", &.{ .{ "grid-area", "1 / 2 / 3 / 4" }, .{ "grid-row-start", "1" }, .{ "grid-column-end", "4" } });
    try expect("border-radius:10px 20%/5px", &.{ .{ "border-top-left-radius", "10px 5px" }, .{ "border-top-right-radius", "20% 5px" } });
    try expect("text-decoration:underline red", &.{
        .{ "text-decoration-line", "underline" }, .{ "text-decoration-color", "rgb(255, 0, 0)" }, .{ "text-decoration-style", "solid" },
    });
    try expect("background:url(a/x.png) no-repeat 10% 20px / cover red", &.{
        .{ "background-color", "rgb(255, 0, 0)" }, .{ "background-image", "url(\"a/x.png\")" }, .{ "background-position", "10% 20px" },
        .{ "background-size", "cover" },           .{ "background-repeat", "no-repeat" },
    });
    try expect("list-style:square inside", &.{ .{ "list-style-type", "square" }, .{ "list-style-position", "inside" } });
    try expectIn("border:2px solid red;color:lime", "border:inherit;border-left-color:initial;color:blue", &.{
        .{ "border-top-width", "2px" }, .{ "border-top-color", "rgb(255, 0, 0)" }, .{ "border-left-color", "rgb(0, 0, 255)" },
    });
}

test "shorthands with an order of their own are written like Chrome writes them" {
    try expect("", &.{
        .{ "text-decoration", "none" },
        .{ "outline", "rgb(0, 0, 0) none 3px" },
        .{ "border-radius", "0px" },
        .{ "background", "rgba(0, 0, 0, 0) none repeat scroll 0% 0% / auto padding-box border-box" },
        .{ "font", "16px \"Times New Roman\"" },
    });
    const cases = [_][3][]const u8{
        .{ "text-decoration:underline", "text-decoration", "underline" },
        .{ "text-decoration:underline wavy red 3px", "text-decoration", "underline 3px wavy rgb(255, 0, 0)" },
        .{ "text-decoration:underline black", "text-decoration", "underline rgb(0, 0, 0)" },
        .{ "text-decoration:none red", "text-decoration", "rgb(255, 0, 0)" },
        .{ "text-decoration:LINE-THROUGH overline underline from-font", "text-decoration", "underline overline line-through from-font" },
        .{ "outline:1px solid red", "outline", "rgb(255, 0, 0) solid 1px" },
        .{ "border-radius:1px 2px 3px 4px / 5px 6px 7px 8px", "border-radius", "1px 2px 3px 4px / 5px 6px 7px 8px" },
        .{ "border-radius:10px 20%/5px", "border-radius", "10px 20% / 5px" },
        .{ "border-radius:1px 2px / 1px 2px", "border-radius", "1px 2px" },
        .{ "border-top-left-radius:3px 4px", "border-radius", "3px 0px 0px / 4px 0px 0px" },
        .{ "background:red", "background", "rgb(255, 0, 0) none repeat scroll 0% 0% / auto padding-box border-box" },
        .{ "background:repeat no-repeat fixed center / 10px content-box", "background", "rgba(0, 0, 0, 0) none repeat-x fixed 50% 50% / 10px auto content-box content-box" },
        .{ "background:padding-box content-box red", "background", "rgb(255, 0, 0) none repeat scroll 0% 0% / auto padding-box content-box" },
        .{ "font:20px serif", "font", "20px serif" },
        .{ "font:italic bold 20px/1.5 \"A B\",x", "font", "italic 700 20px / 30px \"A B\", x" },
    };
    for (cases) |c| try expect(c[0], &.{.{ c[1], c[2] }});
    try expect("background:round;background:repeat red no-repeat", &.{.{ "background-repeat", "round" }});
}

test "positions and sizes of backgrounds are lengths from the start" {
    const positions = [_][2][]const u8{
        .{ "left", "0% 50%" },                                            .{ "10px", "10px 50%" },           .{ "top right", "100% 0%" },
        .{ "bottom", "50% 100%" },                                        .{ "left 5px", "0% 5px" },         .{ "left 5px top 6px", "5px 6px" },
        .{ "right 10% bottom", "90% 100%" },                              .{ "right 0 top 0", "100% 0px" },  .{ "calc(10% + 2px) 1em", "calc(10% + 2px) 16px" },
        .{ "right 5px bottom 6px", "calc(100% - 5px) calc(100% - 6px)" }, .{ "CENTER, 1px 2px", "50% 50%" },
    };
    for (positions) |c| {
        const text = try std.mem.concat(testing.allocator, u8, &.{ "background-position:", c[0] });
        defer testing.allocator.free(text);
        try expect(text, &.{.{ "background-position", c[1] }});
    }
    try expect("background-size:auto auto", &.{.{ "background-size", "auto" }});
    try expect("background-size:2em calc(10% + 1px)", &.{.{ "background-size", "32px calc(10% + 1px)" }});
}

test "backgrounds have a value for each layer of the image" {
    try expect("background:url(a.png) 1px/2px, linear-gradient(red,blue) no-repeat fixed content-box green", &.{
        .{ "background", "url(\"a.png\") repeat scroll 1px 50% / 2px auto padding-box border-box, rgb(0, 128, 0) linear-gradient(rgb(255, 0, 0), rgb(0, 0, 255)) no-repeat fixed 0% 0% / auto content-box content-box" },
        .{ "background-image", "url(\"a.png\"), linear-gradient(rgb(255, 0, 0), rgb(0, 0, 255))" },
        .{ "background-position", "1px 50%, 0% 0%" },
        .{ "background-origin", "padding-box, content-box" },
        .{ "background-color", "rgb(0, 128, 0)" },
    });
    try expect("background:none,none", &.{ .{ "background-image", "none, none" }, .{ "background-repeat", "repeat, repeat" } });
    try expect("background-size:cover,auto;background-repeat:round;background-image:url(a),url(b),url(c)", &.{
        .{ "background-size", "cover, auto, cover" }, .{ "background-repeat", "round, round, round" },
    });
    try expect("background-position:1px 2px,3px", &.{.{ "background-position", "1px 2px" }});
    const invalid = [_][]const u8{
        "red,none",                         "url(a.png),", "url(a.png),,red", "red blue",  "foo",                 "url(a.png) url(b.png)", "1px red 2px",
        "border-box border-box border-box", "red / cover", "scroll local",    "0 0 / red", "0 0 / cover / cover",
    };
    for (invalid) |value| {
        const text = try std.mem.concat(testing.allocator, u8, &.{ "background:lime;background:", value });
        defer testing.allocator.free(text);
        try expect(text, &.{ .{ "background-color", "rgb(0, 255, 0)" }, .{ "background-image", "none" } });
    }
    try expect("background:0 0 / cover red", &.{ .{ "background-size", "cover" }, .{ "background-position", "0px 0px" }, .{ "background-color", "rgb(255, 0, 0)" } });
    try expect("background:text red", &.{ .{ "background-clip", "text" }, .{ "background-origin", "padding-box" } });
}

test "computed images have absolute lengths and colours" {
    const cases = [_][2][]const u8{
        .{ "url( a.png )", "url(\"a.png\")" },
        .{ "URL('a\\'b')", "url(\"a'b\")" },
        .{ "url()", "url(\"\")" },
        .{ "linear-gradient(to right,red,blue 50%)", "linear-gradient(to right, rgb(255, 0, 0), rgb(0, 0, 255) 50%)" },
        .{ "linear-gradient(180deg,red,blue)", "linear-gradient(rgb(255, 0, 0), rgb(0, 0, 255))" },
        .{ "linear-gradient(to bottom,red,30%,currentcolor 2em)", "linear-gradient(rgb(255, 0, 0), 30%, rgb(0, 255, 0) 40px)" },
        .{ "linear-gradient(red 10% 20%,rgba(0,0,0,.5))", "linear-gradient(rgb(255, 0, 0) 10%, rgb(255, 0, 0) 20%, rgba(0, 0, 0, 0.5))" },
        .{ "conic-gradient(red 0deg,blue 90deg)", "conic-gradient(rgb(255, 0, 0) 0deg, rgb(0, 0, 255) 90deg)" },
    };
    for (cases) |c| {
        const text = try std.mem.concat(testing.allocator, u8, &.{ "color:lime;font-size:20px;background-image:", c[0] });
        defer testing.allocator.free(text);
        try expect(text, &.{.{ "background-image", c[1] }});
    }
}

test "font families have quotes only where they need them" {
    try expect("font-family:SANS-SERIF, Foo   Bar, 'Arial', \"serif\", '1a'", &.{
        .{ "font-family", "sans-serif, \"Foo Bar\", Arial, \"serif\", \"1a\"" },
    });
    const quoted = [_][]const u8{
        "\"inherit\"", "\"INHERIT\"", "\"revert-layer\"", "\"default\"", "\"Sans-Serif\"", "\"system-ui\"", "\"math\"", "\"\"",
        "\"-\"",       "\"--x\"",     "\"-1a\"",          "\" a \"",     "\"a  b\"",       "\"a,b\"",       "\"a.b\"",  "\"a'b\"",
        "\"a\\\"b\"",  "\"a\\\\b\"",  "\"a\\a b\"",
    };
    for (quoted) |name| {
        const text = try std.mem.concat(testing.allocator, u8, &.{ "font-family:", name });
        defer testing.allocator.free(text);
        try expect(text, &.{.{ "font-family", name }});
    }
    const others = [_][2][]const u8{
        .{ "\"none\"", "none" }, .{ "\"ui-serif\"", "ui-serif" }, .{ "'a\"b'", "\"a\\\"b\"" },
        .{ "a\\ b", "\"a b\"" }, .{ "\\31 x", "\"1x\"" },         .{ "\"_a\", SYSTEM-UI", "_a, system-ui" },
    };
    for (others) |c| {
        const text = try std.mem.concat(testing.allocator, u8, &.{ "font-family:", c[0] });
        defer testing.allocator.free(text);
        try expect(text, &.{.{ "font-family", c[1] }});
    }
}

test "a text decoration names its lines once and together" {
    const invalid = [_][]const u8{ "underline red overline", "underline underline", "none underline", "underline red blue", "underline solid solid", " ", "underline foo" };
    for (invalid) |value| {
        const text = try std.mem.concat(testing.allocator, u8, &.{ "text-decoration:overline;text-decoration:", value });
        defer testing.allocator.free(text);
        try expect(text, &.{ .{ "text-decoration-line", "overline" }, .{ "text-decoration-color", "rgb(0, 0, 0)" } });
    }
    try expect("text-decoration:red overline underline", &.{ .{ "text-decoration-line", "underline overline" }, .{ "text-decoration-color", "rgb(255, 0, 0)" } });
}

test "place shorthands take values of two words" {
    const cases = [_][4][]const u8{
        .{ "place-items", "safe center", "safe center", "safe center" },
        .{ "place-items", "center unsafe end", "center", "unsafe end" },
        .{ "place-items", "last baseline start", "last baseline", "start" },
        .{ "place-items", "first baseline last baseline", "baseline", "last baseline" },
        .{ "place-items", "center left", "center", "left" },
        .{ "place-items", "left", "normal", "normal" },
        .{ "place-items", "safe", "normal", "normal" },
        .{ "place-items", "center safe", "normal", "normal" },
        .{ "place-items", "center center center", "normal", "normal" },
        .{ "place-items", "space-between", "normal", "normal" },
        .{ "place-content", "first baseline", "baseline", "start" },
        .{ "place-content", "last baseline", "normal", "normal" },
        .{ "place-content", "space-between center", "space-between", "center" },
        .{ "place-content", "self-start", "normal", "normal" },
        .{ "place-self", "auto unsafe flex-end", "auto", "unsafe flow-end" },
        .{ "place-self", "anchor-center", "anchor-center", "anchor-center" },
    };
    for (cases) |c| {
        const text = try std.mem.concat(testing.allocator, u8, &.{ c[0], ":", c[1] });
        defer testing.allocator.free(text);
        const property = css.properties.find(c[0]).?;
        try expect(text, &.{ .{ property.longhands[0], c[2] }, .{ property.longhands[1], c[3] } });
    }
    try testing.expect(css.properties.find("align-items").?.supports.?("safe center"));
    try testing.expect(css.properties.find("place-items").?.supports.?("safe center left"));
    try testing.expect(!css.properties.find("place-items").?.supports.?("center safe"));
    const gap = css.properties.find("gap").?.supports.?;
    for ([_][]const u8{ "normal", "Normal 1px", "calc(1px + 1%) normal", "normal normal", "1px 2%" }) |value| try testing.expect(gap(value));
    for ([_][]const u8{ "normally", "normal1px", "normal red", "red normal", "normal 1px 1px" }) |value| try testing.expect(!gap(value));
}

test "names of grid lines may begin with span" {
    try expect("grid-column:spaniel", &.{ .{ "grid-column-end", "spaniel" }, .{ "grid-column", "spaniel" } });
    try expect("grid-column:span-x / 2", &.{ .{ "grid-column-start", "span-x" }, .{ "grid-column-end", "2" } });
    try expect("grid-column:SPAN 2", &.{.{ "grid-column-end", "auto" }});
    try expect("grid-column:3;grid-column:span", &.{.{ "grid-column-start", "3" }});
}

test "clipping stays next to an axis that scrolls" {
    // Measured in the pinned Chrome: `clip auto` stays, though the specification says `hidden auto`.
    try expect("overflow:clip auto", &.{ .{ "overflow", "clip auto" }, .{ "overflow-x", "clip" } });
    try expect("overflow:visible clip", &.{.{ "overflow", "visible clip" }});
}

test "border widths are whole pixels, and zero without a style" {
    try expect("border-top:thick double;border-top-width:1.5px;border-left:0.3px solid", &.{ .{ "border-top-width", "1px" }, .{ "border-left-width", "1px" } });
    try expect("border-width:5px;border-right-style:hidden", &.{ .{ "border-top-width", "0px" }, .{ "border-right-width", "0px" } });
}

test "colours, numbers and lengths are written as Chrome writes them" {
    const colors = [_][2][]const u8{
        .{ "rgba(0,255,0,0.25)", "rgba(0, 255, 0, 0.25)" },      .{ "rgba(0,255,0,0.251)", "rgba(0, 255, 0, 0.25)" },
        .{ "rgba(1,2,3,0.5)", "rgba(1, 2, 3, 0.5)" },            .{ "rgba(1,2,3,.333)", "rgba(1, 2, 3, 0.333)" },
        .{ "rgba(1,2,3,0.999)", "rgb(1, 2, 3)" },                .{ "rgba(1,2,3,0.005)", "rgba(1, 2, 3, 0.004)" },
        .{ "#1234", "rgba(17, 34, 51, 0.267)" },                 .{ "currentcolor", "rgb(0, 0, 0)" },
        .{ "hsl(120 50% 50% / 0.1)", "rgba(64, 191, 64, 0.1)" },
    };
    for (colors) |c| {
        const css_text = try std.mem.concat(testing.allocator, u8, &.{ "background-color:", c[0] });
        defer testing.allocator.free(css_text);
        try expect(css_text, &.{.{ "background-color", c[1] }});
    }
    try expect("opacity:1.7", &.{.{ "opacity", "1" }});
    try expect("opacity:50%", &.{.{ "opacity", "0.5" }});
    try expect("opacity:0.3333333", &.{.{ "opacity", "0.333333" }});
    try expect("width:1e6px;height:1234567.5px;left:0.00001px;top:-0.5px", &.{
        .{ "width", "1e+06px" }, .{ "height", "1.23457e+06px" }, .{ "left", "1e-05px" }, .{ "top", "-0.5px" },
    });
    try expect("width:calc(1px + 2em);max-width:50%;max-height:calc(10% - 3px);width:33px", &.{
        .{ "width", "33px" }, .{ "max-width", "50%" }, .{ "max-height", "calc(10% - 3px)" },
    });
    try expect("z-index:3", &.{.{ "z-index", "3" }});
    try expect("z-index:1.5", &.{.{ "z-index", "auto" }});
    try expect("box-shadow:1px 2px red, inset 0 0 3px 1px;text-shadow:1px 1px", &.{
        .{ "box-shadow", "rgb(255, 0, 0) 1px 2px 0px 0px, rgb(0, 0, 0) 0px 0px 3px 1px inset" },
        .{ "text-shadow", "rgb(0, 0, 0) 1px 1px 0px" },
    });
}

test "alignment keywords name the flow, not the flex container" {
    try expect("align-self:flex-end;justify-content:flex-start;align-items:safe flex-end;justify-items:auto;align-content:first baseline", &.{
        .{ "align-self", "flow-end" },  .{ "justify-content", "flow-start" }, .{ "align-items", "safe flow-end" },
        .{ "justify-items", "normal" }, .{ "align-content", "baseline" },
    });
}

test "font sizes and what depends on them are inherited in pixels" {
    try expectIn("font-size:2em;line-height:150%;letter-spacing:0.1em;font-weight:bold", "", &.{
        .{ "font-size", "32px" }, .{ "line-height", "48px" }, .{ "letter-spacing", "3.2px" }, .{ "font-weight", "700" },
    });
    try expectIn("line-height:1.5", "font-size:20px", &.{.{ "line-height", "30px" }});
    try expectIn("font-size:20px", "font-size:smaller;width:2em", &.{ .{ "font-size", "16.6667px" }, .{ "width", "33.3333px" } });
    try expectIn("font-weight:300", "font-weight:bolder", &.{.{ "font-weight", "400" }});
    try expect("font-size:xx-large", &.{.{ "font-size", "32px" }});
    // Monospace text is smaller, unless the size was given in pixels.
    try expect("font-family:monospace", &.{.{ "font-size", "13px" }});
    try expectIn("font-family:monospace", "font-family:serif", &.{.{ "font-size", "16px" }});
    try expectIn("font-size:20px", "font-family:monospace", &.{.{ "font-size", "20px" }});
}

test "floats, positioned boxes and flex items are blocks" {
    try expect("float:left;display:inline-flex", &.{ .{ "display", "flex" }, .{ "float", "left" } });
    try expect("position:absolute;float:left", &.{ .{ "display", "block" }, .{ "float", "none" } });
    try expect("position:fixed;display:inline-table", &.{.{ "display", "table" }});
    try expect("float:left;display:list-item", &.{.{ "display", "list-item" }});
    try expect("position:absolute;display:none", &.{.{ "display", "none" }});
    try expectIn("display:grid", "min-width:auto", &.{ .{ "display", "block" }, .{ "min-width", "auto" } });
}

test "revert goes back to the style of the browser" {
    var browser = try css.parser.parseStylesheet(testing.allocator, "div { display: block; margin-top: 8px; }", .{});
    defer browser.deinit();
    var author = try css.parser.parseStylesheet(testing.allocator, "div { display: flex; display: revert; margin-top: 1px; float: revert; }", .{});
    defer author.deinit();
    const elements = [_]css.Element{.{ .tag = "div" }};
    const sources = [_]css.cascade.StyleSheetSource{ .{ .sheet = &browser, .origin = .user_agent }, .{ .sheet = &author } };
    var style = try css.cascade.computeElementStyle(testing.allocator, &elements, 0, &sources, "margin-top: revert", null, media, .{});
    defer style.deinit();
    try testing.expectEqualStrings("block", style.getOrInitial("display"));
    try testing.expectEqualStrings("8px", style.getOrInitial("margin-top"));
    try testing.expectEqualStrings("none", style.getOrInitial("float"));
}

fn expectLayered(class: []const u8, inline_style: ?[]const u8, expected: []const [2][]const u8) !void {
    var browser = try css.parser.parseStylesheet(testing.allocator, "div { display: block; width: 7px; }", .{});
    defer browser.deinit();
    var author = try css.parser.parseStylesheet(testing.allocator,
        \\@layer base, middle, theme;
        \\@layer base { .a { width: 80px } .b { width: 70px } .c { width: 80px !important } .d { width: 9px } .e { margin: var(--five) }
        \\  .f { border: 2px solid red } .g { --v: base } .h { width: 1px } .i { width: revert-layer !important } .k { width: 3px } }
        \\@layer middle { .h { width: revert } .k { width: revert-layer } }
        \\@layer theme { .a { width: revert-layer; display: revert-layer } .b { width: 60px } .c { width: revert-layer !important }
        \\  .d { width: revert-layer !important } .e { margin-top: revert-layer } .f { border: var(--none, revert-layer) }
        \\  .g { --v: theme; --v: revert-layer } .h { width: revert-layer } .j { width: 5px; width: revert-layer } .k { width: revert-layer } }
        \\.b { width: revert-layer } .d { width: 5px !important } .i { width: 4px } .l { width: 33px }
    , .{});
    defer author.deinit();
    const elements = [_]css.Element{.{ .tag = "div", .classes = &.{class} }};
    const sources = [_]css.cascade.StyleSheetSource{ .{ .sheet = &browser, .origin = .user_agent }, .{ .sheet = &author } };
    var parent = try styleOf("--five: 5px", null);
    defer parent.deinit();
    var style = try css.cascade.computeElementStyle(testing.allocator, &elements, 0, &sources, inline_style, &parent, media, .{});
    defer style.deinit();
    for (expected) |e| {
        testing.expectEqualStrings(e[1], style.get(e[0]) orelse "") catch |err| {
            std.debug.print("{s} of .{s}\n", .{ e[0], class });
            return err;
        };
    }
}

test "revert-layer goes back to the layers before" {
    try expectLayered("a", null, &.{ .{ "width", "80px" }, .{ "display", "block" } });
    try expectLayered("b", null, &.{.{ "width", "60px" }});
    // An important declaration leaves the weaker layers too, and with them its own importance.
    try expectLayered("c", null, &.{.{ "width", "80px" }});
    try expectLayered("d", null, &.{.{ "width", "9px" }});
    try expectLayered("i", null, &.{.{ "width", "7px" }});
    try expectLayered("e", null, &.{ .{ "margin-top", "5px" }, .{ "margin-left", "5px" } });
    try expectLayered("f", null, &.{ .{ "border-top-width", "2px" }, .{ "border-left-color", "red" } });
    try expectLayered("g", null, &.{.{ "--v", "base" }});
    try expectLayered("h", null, &.{.{ "width", "7px" }});
    try expectLayered("j", null, &.{.{ "width", "7px" }});
    try expectLayered("k", null, &.{.{ "width", "3px" }});
    try expectLayered("l", "width: revert-layer", &.{.{ "width", "33px" }});
    try expectLayered("l", "width: revert", &.{.{ "width", "7px" }});
}

test "longhands are listed once and in order" {
    const names = css.properties.longhands;
    for (names[1..], names[0 .. names.len - 1]) |name, before| try testing.expect(std.mem.lessThan(u8, before, name));
    for (names) |name| try testing.expectEqual(0, css.properties.find(name).?.longhands.len);
}

test "numbers keep six digits, and halves go to the even one" {
    try expect("margin: 54.65625px 109.34375px -1.0000005px 1234567px; opacity: 0.3333333; border-spacing: 2px 2px", &.{
        .{ "margin-top", "54.6562px" },      .{ "margin-right", "109.344px" }, .{ "margin-bottom", "-1px" },
        .{ "margin-left", "1.23457e+06px" }, .{ "opacity", "0.333333" },       .{ "border-spacing", "2px" },
    });
}

test "the caret has the colour of the text unless something sets it" {
    try expect("color: red", &.{.{ "caret-color", "rgb(255, 0, 0)" }});
    try expect("color: red; caret-color: auto", &.{.{ "caret-color", "rgb(255, 0, 0)" }});
    try expectIn("caret-color: blue", "color: red", &.{.{ "caret-color", "rgb(0, 0, 255)" }});
}

test "math functions are numbers for an element" {
    try expectIn("font-size: 10px", "z-index: calc(sign(-3) * 7.5); order: round(up, 2.1, 1); flex-grow: calc(1 / 4); opacity: calc(20% + 5%); font-size: calc(1em + 10px)", &.{
        .{ "z-index", "-7" },   .{ "order", "3" },        .{ "flex-grow", "0.25" },
        .{ "opacity", "0.25" }, .{ "font-size", "20px" },
    });
    try expectIn("font-size: 10px", "width: round(2em, 15px); height: hypot(3em, 40px); margin-left: calc(50% - 2em); margin-right: min(10%, 2em); top: calc(abs(-1em) + 1vw)", &.{
        .{ "width", "15px" },                  .{ "height", "50px" }, .{ "margin-left", "calc(50% - 20px)" },
        .{ "margin-right", "min(10%, 20px)" }, .{ "top", "13.2px" },
    });
    try expect("transition-delay: max(1s, 200ms); z-index: calc(infinity); order: calc(NaN); left: calc(infinity * 1px); right: calc(-1px * infinity)", &.{
        .{ "transition-delay", "1s" }, .{ "z-index", "2147483647" },   .{ "order", "0" },
        .{ "left", "3.35544e+07px" },  .{ "right", "-3.35544e+07px" },
    });
}

test "a size of the font with a function follows the default size of the family like one without" {
    for ([_][]const u8{ "1em", "calc(1em + 0px)", "max(100%, 1px)", "2ex" }) |size| {
        const parent = try std.mem.concat(std.testing.allocator, u8, &.{ "font-size: ", size });
        defer std.testing.allocator.free(parent);
        try expectIn(parent, "font-family: monospace", &.{.{ "font-size", "13px" }});
    }
    try expectIn("font-size: calc(10px + 6px)", "font-family: monospace", &.{.{ "font-size", "16px" }});
}

test "a line of a grid with a function is a whole number" {
    try expect("grid-row-start: calc(5 / 2); grid-column-end: span calc(1.2 * 2)", &.{ .{ "grid-row-start", "3" }, .{ "grid-column-end", "span 2" } });
}

test "units that depend on the viewport or a font are pixels" {
    try expect("font-size: 20px; width: 10vmin; height: 10VMAX; margin-top: 10svh; margin-left: 40Q; padding-left: 3ch; padding-top: calc(1dvw + 1px)", &.{
        .{ "width", "24px" },            .{ "height", "32px" },       .{ "margin-top", "24px" },
        .{ "margin-left", "37.7953px" }, .{ "padding-left", "30px" }, .{ "padding-top", "4.2px" },
    });
}

test "what only looks like a function or a unit stays" {
    try expect("background-image: url(calc\\(1px\\).png); content: 'min(1px, 2px) 3ch'; grid-template-columns: [a3ch] minmax(calc(1px + 1px), 1fr)", &.{
        .{ "content", "'min(1px, 2px) 3ch'" }, .{ "grid-template-columns", "[a3ch] minmax(2px, 1fr)" },
    });
}

test "translate, rotate and scale" {
    try expect("", &.{ .{ "translate", "none" }, .{ "rotate", "none" }, .{ "scale", "none" } });
    try expect("translate: 1em 0; rotate: 0 0 1 0.5turn; scale: 50%", &.{ .{ "translate", "16px" }, .{ "rotate", "180deg" }, .{ "scale", "0.5" } });
    try expect("translate: 10% 0% 1in; rotate: 45deg 0 1 0; scale: 2 2 1", &.{ .{ "translate", "10% 0% 96px" }, .{ "rotate", "y 45deg" }, .{ "scale", "2" } });
    try expect("translate: calc(1em + 10%); rotate: atan(1); scale: 1 calc(pow(2, 3))", &.{ .{ "translate", "calc(10% + 16px)" }, .{ "rotate", "45deg" }, .{ "scale", "1 8" } });
    try expect("translate: 1 2; rotate: 45; scale: 1px", &.{ .{ "translate", "none" }, .{ "rotate", "none" }, .{ "scale", "none" } });
}

test "math functions in colours" {
    try expect("--h: 100; color: hsl(calc(var(--h) + 20) 100% 50%); background-color: rgb(calc(5% + 15%), calc(40% / 2), calc(5% * 4)); border-top-color: rgb(clamp(10, 20, 30) 0 max(1, 2) / calc(1 / 2))", &.{
        .{ "color", "rgb(0, 255, 0)" }, .{ "background-color", "rgb(51, 51, 51)" }, .{ "border-top-color", "rgba(20, 0, 2, 0.5)" },
    });
}

test "progress and the sign of zero" {
    try expect("flex-grow: progress(5em, 0px, 10em); opacity: progress(200px, 0px, 100px); order: calc(10 * progress(no-clamp 3, 1, 2)); flex-shrink: progress(2, 1, 1)", &.{
        .{ "flex-grow", "0.5" }, .{ "opacity", "1" }, .{ "order", "20" }, .{ "flex-shrink", "0" },
    });
    for ([_]struct { []const u8, []const u8 }{
        .{ "min(0, -0)", "-1" }, .{ "max(-0, 0)", "1" }, .{ "mod(-1, -1)", "-1" }, .{ "mod(-1, 1)", "1" }, .{ "rem(-1, 1)", "-1" }, .{ "rem(1, -1)", "1" },
    }) |case| {
        const style = try std.mem.concat(testing.allocator, u8, &.{ "z-index: clamp(-1, 1 / sign(", case[0], "), 1)" });
        defer testing.allocator.free(style);
        try expect(style, &.{.{ "z-index", case[1] }});
    }
}

test "a small difference of large lengths is exact" {
    try expect("width: calc((1vw - 3.1999px) * 10000000); height: calc((100vh - 239px) * 60000)", &.{ .{ "width", "1000px" }, .{ "height", "60000px" } });
}

test "values with math functions are supported when they are valid" {
    const supported = [_][2][]const u8{
        .{ "width", "calc(NaN * 1px)" }, .{ "color", "rgb(clamp(10, 20, 30) 0 0)" }, .{ "letter-spacing", "clamp(none, 30px, 33px)" }, .{ "z-index", "round(1.5, 1)" }, .{ "transform", "scale(sqrt(4))" },
    };
    for (supported) |case| testing.expect(css.supportsDeclaration(case[0], case[1])) catch |err| {
        std.debug.print("{s}: {s}\n", .{ case[0], case[1] });
        return err;
    };
    const others = [_][2][]const u8{
        .{ "width", "calc(1s)" }, .{ "z-index", "calc(1px)" }, .{ "width", "calc(1px * sibling-index())" }, .{ "transition-delay", "calc(sign(50%) * 1s)" }, .{ "color", "hsl(calc(sign(50%) * 1deg) 82% 43%)" }, .{ "no-such", "calc(1px)" }, .{ "opacity", "progress(1px * 1px, 1px * 1px, 1px * 1px)" },
    };
    for (others) |case| testing.expect(!css.supportsDeclaration(case[0], case[1])) catch |err| {
        std.debug.print("{s}: {s}\n", .{ case[0], case[1] });
        return err;
    };
}

test "ex and ch are what the font of the element says" {
    const Fake = struct {
        fn measure(_: *const anyopaque, style: *const css.ComputedStyle) css.FontUnits.Sizes {
            const wide = std.mem.eql(u8, style.getOrInitial("font-family"), "Wide");
            return .{ .ex = style.font_size * 0.75, .ch = style.font_size * @as(f32, if (wide) 2 else 1) };
        }
    };
    var with_fonts = media;
    with_fonts.fonts = .{ .ctx = &media, .serial = 1, .measure = Fake.measure };
    const elements = [_]css.Element{.{ .tag = "div" }};
    var parent = try css.cascade.computeElementStyle(testing.allocator, &elements, 0, &.{}, "font-size: 20px; font-family: Wide", null, with_fonts, .{});
    defer parent.deinit();
    var style = try css.cascade.computeElementStyle(testing.allocator, &elements, 0, &.{}, "font-size: 2ch; font-family: Narrow; width: 3CH; height: calc(1ex + 1px)", &parent, with_fonts, .{});
    defer style.deinit();
    try testing.expectEqual(80, style.font_size);
    try testing.expectEqualStrings("240px", style.get("width").?);
    try testing.expectEqualStrings("61px", style.get("height").?);
}

test "a control is no inline box and no part of a table" {
    const Case = struct { []const u8, []const css.Attribute, []const [2][]const u8 };
    const control = [_][2][]const u8{ .{ "inline", "inline-block" }, .{ "table-cell", "inline-block" }, .{ "inline-table", "inline-block" }, .{ "table", "block" }, .{ "flex", "flex" }, .{ "contents", "none" }, .{ "none", "none" } };
    for ([_]Case{
        .{ "input", &.{}, &control },
        .{ "select", &.{}, &control },
        .{ "textarea", &.{}, &control },
        .{ "progress", &.{}, &control },
        .{ "button", &.{}, &.{ .{ "inline", "inline-block" }, .{ "table", "block" }, .{ "contents", "contents" } } },
        .{ "input", &.{.{ .name = "type", .value = "Image" }}, &.{ .{ "inline", "inline" }, .{ "contents", "none" } } },
        .{ "img", &.{}, &.{ .{ "inline", "inline" }, .{ "contents", "none" } } },
    }) |case| for (case[2]) |pair| {
        const elements = [_]css.Element{ .{ .tag = "html" }, .{ .tag = case[0], .attrs = case[1], .parent = 0 } };
        const text = try std.fmt.allocPrint(testing.allocator, "display: {s}", .{pair[0]});
        defer testing.allocator.free(text);
        errdefer std.debug.print("{s} {s}\n", .{ case[0], pair[0] });
        var style = try css.cascade.computeElementStyle(testing.allocator, &elements, 1, &.{}, text, null, media, .{});
        defer style.deinit();
        try testing.expectEqualStrings(pair[1], style.get("display").?);
    };
}
