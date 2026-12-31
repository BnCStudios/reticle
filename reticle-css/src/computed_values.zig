//! The step from winning declarations to computed values: what depends on the parent, the font or
//! another property of the same element.

const std = @import("std");
const computed_math = @import("computed_math.zig");
const computed_style = @import("computed_style.zig");
const length_value = @import("length_value.zig");
const source_text = @import("source_text.zig");
const media_query = @import("media_query.zig");
const property_table = @import("property_table.zig");
const selector = @import("selector.zig");

const Allocator = std.mem.Allocator;
const ComputedStyle = computed_style.ComputedStyle;
const eql = std.ascii.eqlIgnoreCase;

/// The size of `font-family: monospace` text for each pixel of other text at the default size.
const monospace_scale: f32 = 13.0 / 16.0;

pub fn isRoot(element: selector.Element) bool {
    return element.is_document_element or (element.parent == null and std.ascii.eqlIgnoreCase(element.tag, "html"));
}

/// What else than its declarations and its parent decides the style of an element.
pub const Role = enum(u8) {
    ordinary,
    root,
    /// It has more than a box and its children, so nothing is left of it with `display: contents`
    /// (CSS Display 3, appendix B).
    not_only_a_box,
    /// The same, and what it shows is never part of the lines around it, so it is no `inline` box.
    control,
    /// A `button`, which is a control with children.
    button,

    pub fn of(elements: []const selector.Element, index: usize) Role {
        const element = elements[index];
        if (isRoot(element)) return .root;
        if (!element.isHtml()) return .ordinary;
        if (std.ascii.eqlIgnoreCase(element.tag, "button")) return .button;
        if (std.ascii.eqlIgnoreCase(element.tag, "input") and isImage(element)) return .not_only_a_box;
        if (source_text.matchesAnyIgnoreCase(element.tag, &.{ "input", "meter", "progress", "select", "textarea" })) return .control;
        return if (source_text.matchesAnyIgnoreCase(element.tag, &.{
            "br",  "wbr",   "canvas", "embed",    "object", "audio", "iframe",
            "img", "video", "frame",  "frameset",
        })) .not_only_a_box else .ordinary;
    }

    /// An `input` that is a picture is in a line like any other picture.
    fn isImage(element: selector.Element) bool {
        for (element.attrs) |attr| if (eql(attr.name, "type")) return eql(attr.value, "image");
        return false;
    }
};

pub const Inheritance = struct {
    parent: ?*const ComputedStyle,
    /// The `font-size` before the element's own declarations.
    font_size: ?[]const u8,
    role: Role,
};

/// The properties whose values may have math functions.
pub const Functions = struct {
    scratch: Allocator,
    names: []const []const u8,

    /// Those of the font come before the height of its lines, and that before the rest, which can be relative to both.
    fn resolve(self: Functions, a: Allocator, style: *ComputedStyle, ctx: length_value.LengthContext, step: Step) Allocator.Error!void {
        for (self.names) |name| {
            if (Step.of(name) != step) continue;
            const property = property_table.find(name) orelse continue;
            const raw = style.properties.get(name) orelse continue;
            const text = try computed_math.resolved(self.scratch, property, raw, ctx) orelse continue;
            try style.properties.put(a, name, try a.dupe(u8, text));
        }
    }

    const Step = enum {
        font,
        line,
        rest,

        fn of(name: []const u8) Step {
            return if (isOfFont(name)) .font else if (std.mem.eql(u8, name, "line-height")) .line else .rest;
        }
    };

    fn mayMeasureFont(self: Functions, style: *const ComputedStyle, of_font: bool) bool {
        for (self.names) |name| {
            if (isOfFont(name) != of_font) continue;
            if (computed_math.mayMeasureFont(style.properties.get(name) orelse continue)) return true;
        }
        return false;
    }

    fn isOfFont(name: []const u8) bool {
        return std.mem.eql(u8, name, "font-size") or std.mem.eql(u8, name, "font-weight");
    }

    /// Whether the size of the font is one that follows another, which its pixels no longer say.
    fn sizeIsRelative(self: Functions, style: *const ComputedStyle) Allocator.Error!bool {
        for (self.names) |name| if (std.mem.eql(u8, name, "font-size")) {
            return computed_math.isRelativeToFont(self.scratch, style.properties.get(name) orelse return false);
        };
        return false;
    }
};

pub fn finish(a: Allocator, style: *ComputedStyle, from: Inheritance, functions: Functions, media: media_query.MediaContext) Allocator.Error!void {
    const size_is_relative = try functions.sizeIsRelative(style);
    var of_parent: length_value.LengthContext = .{
        .viewport_width = media.viewport_width,
        .viewport_height = media.viewport_height,
    };
    if (from.parent) |p| of_parent = unitsOf(p, p, media, functions.mayMeasureFont(style, true));
    try functions.resolve(a, style, of_parent, .font);
    try finishFont(a, style, from, size_is_relative, media);
    var ctx = unitsOf(style, from.parent, media, functions.mayMeasureFont(style, false));
    if (from.parent) |p| {
        ctx.line_px = p.line_height;
        ctx.root_line_px = p.root_line_height;
    }
    try functions.resolve(a, style, ctx, .line);
    style.line_height = lineHeight(style, ctx);
    style.root_line_height = if (from.parent) |p| p.root_line_height else style.line_height;
    ctx.line_px = style.line_height;
    ctx.root_line_px = style.root_line_height;
    try functions.resolve(a, style, ctx, .rest);
    for ([_][]const u8{ "letter-spacing", "word-spacing", "text-indent", "line-height" }) |name| {
        const raw = style.properties.get(name) orelse continue;
        const len = length_value.parseLength(raw) orelse continue;
        const share = len.dependsOnPercentage();
        // Lines measure a percentage by the font, and the others by the containing block.
        if (share and !std.mem.eql(u8, name, "line-height")) continue;
        if (!share and len.unit == .px and !len.is_calc and !len.has_math_expr) continue;
        try putPx(a, style, name, len.toPx(ctx));
    }
    try finishBox(a, style, from);
    finishContainer(style, from, ctx);
}

/// What the units in the values of an element with this style measure. `container_of` has the container that it is in.
pub fn unitsOf(style: *const ComputedStyle, container_of: ?*const ComputedStyle, media: media_query.MediaContext, with_font: bool) length_value.LengthContext {
    var ctx = style.lengthContext(media);
    if (with_font) ctx.font = sizesOf(style, media);
    if (container_of) |container| {
        ctx.container_width = container.container_width;
        ctx.container_height = container.container_height;
    }
    return ctx;
}

/// The pixels of a line of text.
fn lineHeight(style: *const ComputedStyle, ctx: length_value.LengthContext) f32 {
    const raw = style.properties.get("line-height") orelse "normal";
    // That of `normal` depends on the font, and is near this in most.
    if (eql(raw, "normal")) return style.font_size * 1.2;
    if (std.fmt.parseFloat(f32, raw)) |times| return @max(0, times * style.font_size) else |_| {}
    const length = length_value.parseLength(raw) orelse return style.font_size * 1.2;
    return @max(0, length.tryToPx(ctx) orelse style.font_size * 1.2);
}

/// Without layout only sizes in pixels are known of a container.
fn finishContainer(style: *ComputedStyle, from: Inheritance, ctx: length_value.LengthContext) void {
    style.container_width = if (from.parent) |p| p.container_width else null;
    style.container_height = if (from.parent) |p| p.container_height else null;
    const kind = style.properties.get("container-type") orelse return;
    const has_size = eql(kind, "size");
    if (!has_size and !eql(kind, "inline-size")) return;
    if (definite(style, "width", ctx)) |width| style.container_width = width;
    if (has_size) if (definite(style, "height", ctx)) |height| {
        style.container_height = height;
    };
}

fn definite(style: *const ComputedStyle, name: []const u8, ctx: length_value.LengthContext) ?f32 {
    const length = length_value.parseLength(style.properties.get(name) orelse return null) orelse return null;
    return if (length.dependsOnPercentage()) null else length.tryToPx(ctx);
}

fn sizesOf(style: *const ComputedStyle, media: media_query.MediaContext) ?length_value.FontUnits.Sizes {
    const fonts = media.fonts orelse return null;
    return fonts.measure(fonts.ctx, style);
}

fn putPx(a: Allocator, style: *ComputedStyle, name: []const u8, px: f32) Allocator.Error!void {
    try style.properties.put(a, name, try std.fmt.allocPrint(a, "{d}px", .{px}));
}

fn finishFont(a: Allocator, style: *ComputedStyle, from: Inheritance, size_is_relative: bool, media: media_query.MediaContext) Allocator.Error!void {
    const parent_size: f32 = if (from.parent) |p| p.font_size else 16;
    const parent_monospace = if (from.parent) |p| p.monospace else false;
    style.font_size = parent_size;
    style.fixed_font_size = if (from.parent) |p| p.fixed_font_size else false;
    if (style.properties.get("font-family")) |family| {
        style.monospace = eql(source_text.trimCss(family), "monospace");
    }

    const declared: ?[]const u8 = if (style.properties.get("font-size")) |raw|
        (if (from.font_size) |inherited| (if (raw.ptr == inherited.ptr) null else raw) else raw)
    else
        null;
    var keyword = false;
    if (declared) |raw| {
        if (fontSizeKeyword(raw)) |size| {
            keyword = true;
            style.font_size = size * @as(f32, if (style.monospace) monospace_scale else 1);
            style.fixed_font_size = false;
        } else if (eql(raw, "larger")) {
            style.font_size = parent_size * 1.2;
        } else if (eql(raw, "smaller")) {
            style.font_size = parent_size / 1.2;
        } else if (length_value.parseLength(raw)) |len| {
            const px = len.tryToPx(.{
                .em_px = parent_size,
                .rem_px = if (from.parent) |p| p.root_font_size else 16,
                .viewport_width = media.viewport_width,
                .viewport_height = media.viewport_height,
                .percent_base = parent_size,
            }) orelse parent_size;
            style.font_size = @max(0, px);
            if (!size_is_relative and !len.isRelativeToFont()) style.fixed_font_size = true;
        }
    }
    // Sizes that go back to the default one follow the family.
    if (!keyword and !style.fixed_font_size and style.monospace != parent_monospace) {
        style.font_size = if (style.monospace) style.font_size * monospace_scale else style.font_size / monospace_scale;
    }
    style.root_font_size = if (from.parent) |p| p.root_font_size else style.font_size;
    if (declared != null or style.font_size != parent_size) try putPx(a, style, "font-size", style.font_size);

    if (style.properties.get("font-weight")) |raw| {
        const parent_weight: f32 = blk: {
            const p = from.parent orelse break :blk 400;
            break :blk fontWeight(p.properties.get("font-weight") orelse break :blk 400);
        };
        const weight: ?[]const u8 = if (eql(raw, "bolder"))
            (if (parent_weight < 350) "400" else if (parent_weight < 550) "700" else "900")
        else if (eql(raw, "lighter"))
            (if (parent_weight < 550) "100" else if (parent_weight < 750) "400" else "700")
        else
            null;
        if (weight) |w| try style.properties.put(a, "font-weight", w);
    }
}

pub fn fontWeight(raw: []const u8) f32 {
    if (eql(raw, "normal")) return 400;
    if (eql(raw, "bold")) return 700;
    const v = std.fmt.parseFloat(f32, raw) catch return 400;
    return if (v >= 1 and v <= 1000) v else 400;
}

fn fontSizeKeyword(raw: []const u8) ?f32 {
    const sizes = [_]struct { []const u8, f32 }{
        .{ "xx-small", 9 }, .{ "x-small", 10 }, .{ "small", 13 },    .{ "medium", 16 },
        .{ "large", 18 },   .{ "x-large", 24 }, .{ "xx-large", 32 }, .{ "xxx-large", 48 },
    };
    for (sizes) |s| if (eql(raw, s[0])) return s[1];
    return null;
}

fn finishBox(a: Allocator, style: *ComputedStyle, from: Inheritance) Allocator.Error!void {
    const position = style.properties.get("position") orelse "static";
    const out_of_flow = eql(position, "absolute") or eql(position, "fixed");
    const floats = if (style.properties.get("float")) |f| !eql(f, "none") else false;
    if (out_of_flow and floats) try style.properties.put(a, "float", "none");

    const in_flex_or_grid = if (from.parent) |p|
        (if (p.properties.get("display")) |d| isFlexOrGrid(d) else false)
    else
        false;
    style.flex_or_grid_item = in_flex_or_grid;
    if (out_of_flow or floats or in_flex_or_grid or from.role == .root) {
        const display = style.properties.get("display") orelse "inline";
        style.inline_by_itself = std.ascii.startsWithIgnoreCase(display, "inline");
        if (blockDisplay(display)) |block| try style.properties.put(a, "display", block);
    }

    if (from.role == .not_only_a_box or from.role == .control) if (style.properties.get("display")) |d| {
        if (eql(d, "contents")) try style.properties.put(a, "display", "none");
    };
    if (from.role == .control or from.role == .button) {
        if (controlDisplay(style.properties.get("display") orelse "inline")) |d| try style.properties.put(a, "display", d);
    }

    const x = style.properties.get("overflow-x") orelse "visible";
    const y = style.properties.get("overflow-y") orelse "visible";
    if (eql(x, "visible") and scrollsOrHides(y)) try style.properties.put(a, "overflow-x", "auto");
    if (eql(y, "visible") and scrollsOrHides(x)) try style.properties.put(a, "overflow-y", "auto");
}

fn isFlexOrGrid(display: []const u8) bool {
    return source_text.matchesAnyIgnoreCase(display, &.{ "flex", "inline-flex", "grid", "inline-grid" });
}

fn scrollsOrHides(overflow: []const u8) bool {
    return source_text.matchesAnyIgnoreCase(overflow, &.{ "hidden", "scroll", "auto" });
}

/// The `display` of a control that is written as `display`, or null when it stays.
fn controlDisplay(display: []const u8) ?[]const u8 {
    if (eql(display, "table")) return "block";
    if (source_text.matchesAnyIgnoreCase(display, &.{
        "inline",          "inline-table",       "table-row",    "table-cell",
        "table-row-group", "table-header-group", "table-column", "table-footer-group",
        "table-caption",   "table-column-group",
    })) return "inline-block";
    return null;
}

/// The `display` of a box that has to be block-level, or null when it stays.
fn blockDisplay(display: []const u8) ?[]const u8 {
    if (eql(display, "inline-flex")) return "flex";
    if (eql(display, "inline-grid")) return "grid";
    if (eql(display, "inline-table")) return "table";
    if (source_text.matchesAnyIgnoreCase(display, &.{
        "inline",             "inline-block",       "table-row",    "table-cell",
        "table-row-group",    "table-header-group", "table-column", "table-footer-group",
        "table-column-group", "table-caption",
    })) return "block";
    return null;
}
