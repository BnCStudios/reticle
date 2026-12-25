//! Authored pages. Only those named `text-...` render text. They ask for the
//! generic families, which both browsers take from the fonts of the host.
//! The `dom-...` pages paint one square for each thing their script reads; its
//! colour is a hash of the result.

const std = @import("std");

pub const viewport = [2]u32{ 320, 240 };

/// One element whose boxes and style are compared.
pub const Target = struct {
    id: []const u8,
    /// Longhands read through `getComputedStyle`.
    properties: []const []const u8,
};

pub const Page = struct {
    id: []const u8,
    html: []const u8,
    targets: []const Target,
};

/// Style is read for authored declarations, so one missing feature stays
/// visible on its own page. `initial-values` covers undeclared properties.
pub const all = [_]Page{
    page("block-flow", &.{
        .{ .id = "a", .properties = &.{ "height", "background-color" } },
        .{ .id = "b", .properties = &.{ "width", "height", "background-color" } },
        .{ .id = "c", .properties = &.{ "width", "height", "margin-left", "background-color" } },
    }),
    page("margin-collapse", &.{
        .{ .id = "a", .properties = &.{ "height", "margin-bottom", "background-color" } },
        .{ .id = "b", .properties = &.{ "height", "margin-top", "background-color" } },
        .{ .id = "outer", .properties = &.{"background-color"} },
        .{ .id = "inner", .properties = &.{ "height", "margin-top", "margin-bottom" } },
        .{ .id = "after", .properties = &.{ "height", "background-color" } },
    }),
    page("padding-border", &.{
        .{ .id = "a", .properties = &.{ "width", "height", "margin-left", "padding-top", "padding-right", "padding-bottom", "padding-left", "border-top-width", "border-left-style", "border-bottom-color" } },
        .{ .id = "b", .properties = &.{ "height", "background-color" } },
        .{ .id = "c", .properties = &.{ "width", "height", "border-top-style", "border-right-width", "border-bottom-width", "border-left-width", "border-top-color" } },
    }),
    page("border-box", &.{
        .{ .id = "a", .properties = &.{ "box-sizing", "width", "height", "padding-left", "border-top-width" } },
        .{ .id = "b", .properties = &.{ "box-sizing", "width", "height", "border-left-width" } },
    }),
    page("percent-size", &.{
        .{ .id = "a", .properties = &.{ "width", "height" } },
        .{ .id = "b", .properties = &.{ "width", "height", "margin-left" } },
        .{ .id = "c", .properties = &.{ "width", "height", "padding-left" } },
    }),
    page("flex-row-grow", &.{
        .{ .id = "row", .properties = &.{ "display", "width", "height", "column-gap" } },
        .{ .id = "a", .properties = &.{ "flex-grow", "flex-shrink", "flex-basis" } },
        .{ .id = "b", .properties = &.{ "flex-grow", "flex-shrink", "flex-basis" } },
        .{ .id = "c", .properties = &.{ "flex-grow", "flex-basis", "height", "align-self" } },
    }),
    page("flex-column-align", &.{
        .{ .id = "col", .properties = &.{ "display", "flex-direction", "justify-content", "align-items", "width", "height" } },
        .{ .id = "a", .properties = &.{ "width", "height" } },
        .{ .id = "b", .properties = &.{ "width", "height" } },
        .{ .id = "c", .properties = &.{ "width", "height", "align-self" } },
    }),
    page("grid-tracks", &.{
        .{ .id = "grid", .properties = &.{ "display", "width", "column-gap", "row-gap", "grid-template-columns", "grid-template-rows" } },
        .{ .id = "a", .properties = &.{"background-color"} },
        .{ .id = "b", .properties = &.{"background-color"} },
        .{ .id = "c", .properties = &.{"background-color"} },
        .{ .id = "d", .properties = &.{ "grid-column-start", "grid-column-end" } },
    }),
    page("absolute-inset", &.{
        .{ .id = "box", .properties = &.{ "position", "width", "height" } },
        .{ .id = "a", .properties = &.{ "position", "left", "top", "width", "height" } },
        .{ .id = "b", .properties = &.{ "position", "right", "bottom", "width", "height" } },
        .{ .id = "c", .properties = &.{ "position", "left", "right", "top", "bottom" } },
    }),
    page("stacking-order", &.{
        .{ .id = "a", .properties = &.{ "position", "z-index", "width" } },
        .{ .id = "b", .properties = &.{ "position", "z-index", "left", "top" } },
        .{ .id = "c", .properties = &.{ "position", "z-index", "left", "top" } },
    }),
    page("overflow-clip", &.{
        .{ .id = "clip", .properties = &.{ "overflow-x", "overflow-y", "width", "height" } },
        .{ .id = "big", .properties = &.{ "width", "height", "margin-left" } },
        .{ .id = "low", .properties = &.{ "width", "height" } },
    }),
    page("opacity-layers", &.{
        .{ .id = "back", .properties = &.{"background-color"} },
        .{ .id = "a", .properties = &.{ "opacity", "background-color" } },
        .{ .id = "b", .properties = &.{"background-color"} },
    }),
    page("current-color", &.{
        .{ .id = "outer", .properties = &.{ "color", "border-top-width", "border-top-color" } },
        .{ .id = "a", .properties = &.{"background-color"} },
        .{ .id = "b", .properties = &.{ "color", "border-top-width", "border-top-color" } },
    }),
    page("min-max-clamp", &.{
        .{ .id = "a", .properties = &.{ "width", "max-width", "height", "min-height" } },
        .{ .id = "b", .properties = &.{ "width", "min-width", "height", "max-height" } },
        .{ .id = "c", .properties = &.{ "width", "height" } },
    }),
    page("cascade-hidden", &.{
        .{ .id = "a", .properties = &.{ "height", "background-color" } },
        .{ .id = "b", .properties = &.{ "height", "background-color" } },
        .{ .id = "c", .properties = &.{ "width", "height", "background-color" } },
    }),
    page("float-clear", &.{
        .{ .id = "a", .properties = &.{ "float", "width", "height" } },
        .{ .id = "b", .properties = &.{ "float", "width", "height" } },
        .{ .id = "c", .properties = &.{ "height", "background-color" } },
        .{ .id = "d", .properties = &.{ "clear", "height" } },
    }),
    page("default-margins", &.{
        .{ .id = "a", .properties = &.{ "height", "background-color" } },
        .{ .id = "p", .properties = &.{ "height", "background-color" } },
    }),
    page("tree-repair", &.{
        .{ .id = "a", .properties = &.{ "height", "background-color" } },
        .{ .id = "b2", .properties = &.{ "height", "background-color" } },
    }),
    page("rounded-corners", &.{
        .{ .id = "a", .properties = &.{ "border-top-left-radius", "width", "height" } },
    }),
    page("linear-gradient", &.{
        .{ .id = "a", .properties = &.{ "background-image", "width", "height" } },
    }),
    page("rounded-shapes", &.{
        .{ .id = "circle", .properties = &.{ "border-top-left-radius", "width", "height" } },
        .{ .id = "clip", .properties = &.{ "overflow-x", "width", "height" } },
    }),
    page("fractional-boxes", &.{
        .{ .id = "a", .properties = &.{ "left", "top", "width", "height" } },
        .{ .id = "bar", .properties = &.{ "left", "width" } },
    }),
    page("group-opacity", &.{
        .{ .id = "a", .properties = &.{"opacity"} },
        .{ .id = "multiply", .properties = &.{"mix-blend-mode"} },
    }),
    page("initial-values", &.{
        .{ .id = "a", .properties = &.{ "display", "position", "width", "margin-left", "padding-top", "opacity" } },
        .{ .id = "b", .properties = &.{ "float", "z-index", "visibility", "box-sizing", "overflow-x", "color" } },
    }),
    page("margins-through", &.{
        .{ .id = "a", .properties = &.{ "height", "margin-top", "margin-bottom" } },
        .{ .id = "b", .properties = &.{ "width", "height", "margin" } },
        .{ .id = "c", .properties = &.{ "height", "margin-bottom" } },
        .{ .id = "d", .properties = &.{ "height", "margin-top" } },
        .{ .id = "e", .properties = &.{ "width", "margin-left", "margin-right", "margin-top" } },
        .{ .id = "f", .properties = &.{ "width", "margin-left", "margin-right" } },
        .{ .id = "g", .properties = &.{ "height", "overflow" } },
        .{ .id = "h", .properties = &.{"margin"} },
    }),
    page("percent-chain", &.{
        .{ .id = "a", .properties = &.{ "width", "height", "padding-top", "padding-left" } },
        .{ .id = "b", .properties = &.{ "width", "height", "margin-left", "margin-right" } },
        .{ .id = "c", .properties = &.{ "height", "min-height" } },
        .{ .id = "d", .properties = &.{ "width", "height" } },
        .{ .id = "e", .properties = &.{ "width", "height", "padding-top" } },
    }),
    page("positioned-static", &.{
        .{ .id = "box", .properties = &.{ "width", "height", "border", "padding" } },
        .{ .id = "a", .properties = &.{ "top", "left", "width" } },
        .{ .id = "b", .properties = &.{ "top", "left", "right", "bottom", "display" } },
        .{ .id = "c", .properties = &.{ "left", "right", "width", "bottom" } },
        .{ .id = "d", .properties = &.{ "left", "margin-left", "margin-right", "top" } },
        .{ .id = "e", .properties = &.{ "left", "right", "top", "bottom", "inset" } },
        .{ .id = "f", .properties = &.{ "left", "top", "right", "bottom" } },
    }),
    page("float-stack", &.{
        .{ .id = "a", .properties = &.{ "float", "margin", "display" } },
        .{ .id = "b", .properties = &.{ "width", "height" } },
        .{ .id = "c", .properties = &.{ "width", "height" } },
        .{ .id = "d", .properties = &.{ "width", "clear" } },
        .{ .id = "e", .properties = &.{ "width", "height" } },
        .{ .id = "f", .properties = &.{ "margin-top", "clear" } },
        .{ .id = "g", .properties = &.{ "display", "height" } },
        .{ .id = "h", .properties = &.{"width"} },
    }),
    page("grid-lines", &.{
        .{ .id = "grid", .properties = &.{ "grid-template-columns", "grid-template-rows", "row-gap", "column-gap" } },
        .{ .id = "a", .properties = &.{ "grid-column", "grid-row", "width" } },
        .{ .id = "b", .properties = &.{ "grid-column-start", "grid-column-end", "grid-row" } },
        .{ .id = "c", .properties = &.{ "grid-area", "height" } },
        .{ .id = "d", .properties = &.{ "width", "height", "margin-top", "margin-left" } },
        .{ .id = "e", .properties = &.{ "justify-self", "align-self", "width" } },
    }),
    page("user-agent-boxes", &.{
        .{ .id = "h1", .properties = &.{ "display", "font-size", "font-weight", "margin-top", "margin-left" } },
        .{ .id = "h3", .properties = &.{ "font-size", "margin-bottom" } },
        .{ .id = "p", .properties = &.{"margin"} },
        .{ .id = "ul", .properties = &.{ "margin", "padding", "list-style-type" } },
        .{ .id = "li", .properties = &.{ "display", "width" } },
        .{ .id = "q", .properties = &.{"margin"} },
        .{ .id = "pre", .properties = &.{ "font-size", "font-family", "margin", "white-space" } },
        .{ .id = "hr", .properties = &.{ "color", "height", "margin", "border" } },
        .{ .id = "set", .properties = &.{ "width", "margin", "padding", "border", "min-width" } },
    }),
    page("table-boxes", &.{
        .{ .id = "t", .properties = &.{ "display", "width", "height", "border-spacing", "box-sizing" } },
        .{ .id = "r", .properties = &.{ "display", "height" } },
        .{ .id = "a", .properties = &.{ "display", "width", "height", "padding", "vertical-align" } },
        .{ .id = "b", .properties = &.{ "width", "height" } },
        .{ .id = "c", .properties = &.{ "width", "height" } },
    }),
    page("aspect-ratio", &.{
        .{ .id = "a", .properties = &.{ "aspect-ratio", "width", "height" } },
        .{ .id = "b", .properties = &.{ "width", "height" } },
        .{ .id = "c", .properties = &.{ "width", "height", "max-height" } },
    }),
    page("text-wrap", &.{
        .{ .id = "a", .properties = &.{ "font-size", "width" } },
        .{ .id = "bold", .properties = &.{"color"} },
        .{ .id = "italic", .properties = &.{"color"} },
        .{ .id = "b", .properties = &.{ "font-size", "color" } },
        .{ .id = "c", .properties = &.{"font-size"} },
    }),
    page("text-lines", &.{
        .{ .id = "a", .properties = &.{"font-size"} },
        .{ .id = "b", .properties = &.{ "line-height", "text-align" } },
        .{ .id = "c", .properties = &.{ "line-height", "text-align" } },
        .{ .id = "d", .properties = &.{"font-size"} },
        .{ .id = "big", .properties = &.{"font-size"} },
        .{ .id = "small", .properties = &.{"font-size"} },
        .{ .id = "e", .properties = &.{"font-size"} },
    }),
    page("text-paint", &.{
        .{ .id = "a", .properties = &.{"color"} },
        .{ .id = "c", .properties = &.{ "color", "opacity" } },
        .{ .id = "group", .properties = &.{ "color", "opacity" } },
        .{ .id = "clip", .properties = &.{ "overflow-x", "height" } },
        .{ .id = "large", .properties = &.{"font-size"} },
    }),
    page("text-breaks", &.{
        .{ .id = "plain", .properties = &.{"white-space"} },
        .{ .id = "empty", .properties = &.{ "width", "height" } },
        .{ .id = "only", .properties = &.{"height"} },
        .{ .id = "clear", .properties = &.{"height"} },
        .{ .id = "attribute", .properties = &.{"height"} },
        .{ .id = "wbr", .properties = &.{"height"} },
        .{ .id = "glued", .properties = &.{"height"} },
        .{ .id = "boxes", .properties = &.{"height"} },
        .{ .id = "pre", .properties = &.{"white-space"} },
        .{ .id = "aligned", .properties = &.{"text-align"} },
    }),
    page("text-line-ends", &.{
        .{ .id = "wrap", .properties = &.{"height"} },
        .{ .id = "fit", .properties = &.{"height"} },
        .{ .id = "nowrap", .properties = &.{"height"} },
        .{ .id = "fitnowrap", .properties = &.{"height"} },
        .{ .id = "pre", .properties = &.{"height"} },
        .{ .id = "joined", .properties = &.{"height"} },
        .{ .id = "parts", .properties = &.{"height"} },
        .{ .id = "fitparts", .properties = &.{"height"} },
        .{ .id = "float", .properties = &.{"text-indent"} },
        .{ .id = "paragraph", .properties = &.{"text-indent"} },
        .{ .id = "bar", .properties = &.{"text-indent"} },
        .{ .id = "broken", .properties = &.{"text-indent"} },
        .{ .id = "empty", .properties = &.{"text-indent"} },
        .{ .id = "own", .properties = &.{"height"} },
        .{ .id = "alone", .properties = &.{"height"} },
        .{ .id = "around", .properties = &.{"height"} },
        .{ .id = "newline", .properties = &.{"height"} },
        .{ .id = "last", .properties = &.{"height"} },
        .{ .id = "boxes", .properties = &.{"width"} },
        .{ .id = "fitboxes", .properties = &.{"width"} },
        .{ .id = "spaced", .properties = &.{"width"} },
        .{ .id = "fitspaced", .properties = &.{"width"} },
        .{ .id = "both", .properties = &.{"width"} },
        .{ .id = "fitboth", .properties = &.{"width"} },
    }),
    page("text-spaces", &.{
        .{ .id = "elements", .properties = &.{"font-size"} },
        .{ .id = "both", .properties = &.{"font-size"} },
        .{ .id = "boxes", .properties = &.{"font-size"} },
        .{ .id = "wrapped", .properties = &.{"height"} },
        .{ .id = "around", .properties = &.{"height"} },
        .{ .id = "flex", .properties = &.{"height"} },
        .{ .id = "fit", .properties = &.{"height"} },
        .{ .id = "table", .properties = &.{"height"} },
        .{ .id = "nowrap", .properties = &.{"height"} },
        .{ .id = "kept", .properties = &.{ "white-space", "height" } },
        .{ .id = "lines", .properties = &.{ "white-space", "height" } },
        .{ .id = "center", .properties = &.{"text-align"} },
        .{ .id = "nested", .properties = &.{"height"} },
    }),
    page("text-families", &.{
        .{ .id = "none", .properties = &.{"font-size"} },
        .{ .id = "arial", .properties = &.{"font-size"} },
        .{ .id = "generic", .properties = &.{"font-size"} },
        .{ .id = "system", .properties = &.{"font-size"} },
        .{ .id = "ui", .properties = &.{"font-size"} },
        .{ .id = "times", .properties = &.{"font-size"} },
        .{ .id = "wrapped", .properties = &.{ "font-size", "line-height" } },
        .{ .id = "large", .properties = &.{ "font-size", "color" } },
        .{ .id = "marks", .properties = &.{"font-size"} },
    }),
    page("text-directions", &.{
        .{ .id = "mixed", .properties = &.{ "font-size", "line-height" } },
        .{ .id = "numbers", .properties = &.{"font-size"} },
        .{ .id = "wrapped", .properties = &.{ "font-size", "width" } },
        .{ .id = "right", .properties = &.{ "text-align", "width" } },
        .{ .id = "boxes", .properties = &.{"font-size"} },
        .{ .id = "isolated", .properties = &.{"font-size"} },
    }),
    page("text-symbols", &.{
        .{ .id = "arrows", .properties = &.{ "font-size", "line-height" } },
        .{ .id = "signs", .properties = &.{"font-size"} },
        .{ .id = "bold", .properties = &.{ "font-size", "font-weight" } },
        .{ .id = "hebrew", .properties = &.{"font-size"} },
        .{ .id = "large", .properties = &.{"font-size"} },
    }),
    page("text-inline-boxes", &.{
        .{ .id = "line", .properties = &.{"width"} },
        .{ .id = "box", .properties = &.{ "width", "height" } },
        .{ .id = "label", .properties = &.{ "font-size", "padding-left" } },
        .{ .id = "two", .properties = &.{ "width", "font-size" } },
    }),
    page("dom-interfaces", &.{
        .{ .id = "s0", .properties = &.{"background-color"} },
        .{ .id = "s1", .properties = &.{"background-color"} },
        .{ .id = "s2", .properties = &.{"background-color"} },
    }),
    page("dom-tree-reading", &.{
        .{ .id = "s0", .properties = &.{"background-color"} },
        .{ .id = "s1", .properties = &.{"background-color"} },
        .{ .id = "s2", .properties = &.{"background-color"} },
    }),
    page("dom-tree-writing", &.{
        .{ .id = "s0", .properties = &.{"background-color"} },
        .{ .id = "s1", .properties = &.{"background-color"} },
        .{ .id = "s2", .properties = &.{"background-color"} },
    }),
    page("dom-attributes", &.{
        .{ .id = "s0", .properties = &.{"background-color"} },
        .{ .id = "s1", .properties = &.{"background-color"} },
        .{ .id = "s2", .properties = &.{"background-color"} },
    }),
    page("dom-collections", &.{
        .{ .id = "s0", .properties = &.{"background-color"} },
        .{ .id = "s1", .properties = &.{"background-color"} },
        .{ .id = "s2", .properties = &.{"background-color"} },
    }),
};

fn page(comptime id: []const u8, targets: []const Target) Page {
    return .{
        .id = id,
        .html = @embedFile("pages/" ++ id ++ ".html"),
        .targets = targets,
    };
}

pub fn find(id: []const u8) ?*const Page {
    for (&all) |*p| if (std.mem.eql(u8, p.id, id)) return p;
    return null;
}

const altered_marker =
    \\<div id="altered" style="position: absolute; left: 0; top: 0; width: 9px; height: 9px; background-color: rgb(255, 0, 255)"></div>
;

/// Adds one visible element, used to prove that a real difference is reported.
pub fn alter(arena: std.mem.Allocator, html: []const u8) ![]const u8 {
    const at = std.mem.indexOf(u8, html, "</body>") orelse return error.NoBody;
    return std.mem.concat(arena, u8, &.{ html[0..at], altered_marker, html[at..] });
}
