const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");
const page_mod = @import("page.zig");

const NodePaintExtra = page_mod.NodePaintExtra;
const PageContext = page_mod.PageContext;
const RenderOptions = page_mod.RenderOptions;
const RenderError = page_mod.RenderError;

pub const MappedStyle = struct {
    style: layout_mod.LayoutStyle = .{},
    extra: NodePaintExtra = .{},
    /// `display: contents`: the children stand in for the box.
    contents: bool = false,
    /// What an element shows instead of its children, by `content: url()`.
    replacement: ?page_mod.DecodedImage = null,
};

/// One element's styles while the family files under `style/` fill them in.
pub const StyleMap = struct {
    page: *PageContext,
    options: RenderOptions,
    cs: *const css_mod.ComputedStyle,
    parent_pointer_events: bool,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
    out: layout_mod.LayoutStyle,
    extra: NodePaintExtra,
};

pub fn mapComputedStyle(
    page: *PageContext,
    options: RenderOptions,
    cs: *const css_mod.ComputedStyle,
    parent_pointer_events: bool,
    vp_w: f32,
    vp_h: f32,
    parent_extra: NodePaintExtra,
) RenderError!MappedStyle {
    var out: layout_mod.LayoutStyle = .{};
    out.pointer_events = parent_pointer_events;
    var extra: NodePaintExtra = .{};

    // Propagate inheritable text paint extras and resolve effective CSS `color-scheme`.
    extra.text_shadows = parent_extra.text_shadows;
    extra.text_decoration = parent_extra.text_decoration;
    extra.text_decoration.is_own = false;
    extra.color_scheme = resolveEffectiveColorScheme(
        cs.get("color-scheme"),
        parent_extra.color_scheme,
        options.color_scheme,
    );
    const scheme = extra.color_scheme;

    out.font_size = cs.font_size;
    const len_ctx: css_mod.LengthContext = .{
        .em_px = cs.font_size,
        .rem_px = cs.root_font_size,
        .viewport_width = vp_w,
        .viewport_height = vp_h,
        .percent_base = vp_w,
    };

    var m: StyleMap = .{
        .page = page,
        .options = options,
        .cs = cs,
        .parent_pointer_events = parent_pointer_events,
        .len_ctx = len_ctx,
        .scheme = scheme,
        .out = out,
        .extra = extra,
    };
    // `text` sets the colour that the families after it use as `currentColor`,
    // and a box shadow in `border` depends on the background.
    try @import("style/positioning.zig").map(&m);
    try @import("style/sizing.zig").map(&m);
    try @import("style/text.zig").map(&m);
    @import("style/effects.zig").map(&m);
    try @import("style/image.zig").map(&m);
    try @import("style/background.zig").map(&m);
    try @import("style/border.zig").map(&m);
    try @import("style/flex.zig").map(&m);
    try @import("style/grid.zig").map(&m);
    @import("style/table.zig").map(&m);

    return .{
        .style = m.out,
        .extra = m.extra,
        .contents = std.ascii.eqlIgnoreCase(css_mod.parser.trimCss(cs.getOrInitial("display")), "contents"),
    };
}

pub fn resolveEffectiveColorScheme(
    raw: ?[]const u8,
    parent_scheme: css_mod.ColorScheme,
    preferred_scheme: css_mod.ColorScheme,
) css_mod.ColorScheme {
    const val = raw orelse return parent_scheme;
    const trimmed = css_mod.parser.trimCss(val);
    if (trimmed.len == 0) return parent_scheme;

    var has_light = false;
    var has_dark = false;
    var has_normal = false;
    var it = std.mem.tokenizeAny(u8, trimmed, " \t\r\n\x0c");
    while (it.next()) |tok| {
        if (std.ascii.eqlIgnoreCase(tok, "light")) {
            has_light = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "dark")) {
            has_dark = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "normal")) {
            has_normal = true;
        }
    }
    if (has_dark and !has_light) return .dark;
    if (has_light and !has_dark) return .light;
    if ((has_light and has_dark) or has_normal) return preferred_scheme;
    return parent_scheme;
}
