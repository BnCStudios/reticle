//! Separates a retained authored CSS appearance from one proved used
//! author surface. This module appoints neither native UA chrome nor a
//! form action. Existing layout, text, edge and clip owners consume it.
const std = @import("std");
const cascade = @import("cascade");

pub const InitialOwner = struct {
    element: cascade.Element,
    static_stock_frame: bool,
    fresh_focus_and_pointer: bool,
    standalone_supported_flow: bool,
    no_generated_content: bool,
    fixed_paint_geometry: bool,
    explicit_selector_authority: bool,
};

pub const UsedTransparentSurface = struct {
    computed_appearance: cascade.Appearance,
    content_box_border: u32,
};

pub fn provesTransparent(style: cascade.Style, owner: InitialOwner) ?UsedTransparentSurface {
    // Separate actual matching role and scope from the specified value.
    // submit/reset/input/disabled/focused controls are not this branch.
    if (!owner.static_stock_frame or !owner.fresh_focus_and_pointer or !owner.standalone_supported_flow or
        !owner.no_generated_content or !owner.fixed_paint_geometry or !owner.explicit_selector_authority or
        !std.ascii.eqlIgnoreCase(owner.element.tag, "button") or owner.element.disabled or owner.element.xml_names or
        owner.element.html_type_values != .folded or owner.element.focus != false or owner.element.focus_within != false)
        return null;
    var has_type = false;
    for (owner.element.attributes) |attr| {
        if (std.ascii.eqlIgnoreCase(attr.name, "type")) {
            if (has_type or !std.ascii.eqlIgnoreCase(attr.value, "button")) return null;
            has_type = true;
        } else {
            // No role, form, action, field manipulation or custom widget
            // attribute borrows this used paint proof.
            const whitelist = [_][]const u8{ "id", "class", "aria-label" };
            for (whitelist) |key| {
                if (std.ascii.eqlIgnoreCase(attr.name, key)) break;
            } else return null;
        }
    }
    if (!has_type or style.appearance != .button or style.background_color == null or style.background_color.?.a != 0 or
        style.hasCornerPaint() or style.box_shadow != null or style.outline_style != null or style.outline_color != null or
        style.background_image != null or style.border_image_source != null or
        style.animation_effect == .possible or (style.visibility orelse .visible) != .visible or
        (style.opacity orelse 1) != 1 or (style.box_sizing orelse .border_box) != .border_box)
        return null;
    const edges = style.borders orelse return null;
    if (edges.style_explicit_mask != 0b1111) return null;
    const top = edges.edges[0];
    if (top.style != .solid or top.width == 0 or
        !(top.color == .transparent or (top.color == .rgb and top.color.rgb.a == 0))) return null;
    for (edges.edges[1..]) |edge| if (!std.meta.eql(top, edge)) return null;
    return .{ .computed_appearance = .button, .content_box_border = top.width };
}

test "explicit author transparent button keeps computed appearance and holds actual other control ownership" {
    const css = "button{appearance:button;background-color:transparent;border:2px solid transparent}";
    const style = try (try cascade.parse(css)).compute(.{ .tag = "button" });
    const attrs = [_]cascade.Attribute{.{ .name = "type", .value = "button" }};
    const admitted: InitialOwner = .{
        .element = .{ .tag = "button", .attributes = &attrs, .html_type_values = .folded, .focus = false, .focus_within = false },
        .static_stock_frame = true,
        .fresh_focus_and_pointer = true,
        .standalone_supported_flow = true,
        .no_generated_content = true,
        .fixed_paint_geometry = true,
        .explicit_selector_authority = true,
    };
    const paint = provesTransparent(style, admitted).?;
    try std.testing.expectEqual(cascade.Appearance.button, paint.computed_appearance);
    try std.testing.expectEqual(@as(u32, 2), paint.content_box_border);
    for ([_]cascade.Element{
        .{ .tag = "input", .attributes = &attrs, .html_type_values = .folded, .focus = false, .focus_within = false },
        .{ .tag = "button", .attributes = &attrs, .html_type_values = .unknown, .focus = false, .focus_within = false },
        .{ .tag = "button", .attributes = &attrs, .html_type_values = .folded, .disabled = true, .focus = false, .focus_within = false },
        .{ .tag = "button", .attributes = &attrs, .html_type_values = .folded, .focus = true, .focus_within = false },
        .{ .tag = "button", .attributes = &attrs, .html_type_values = .folded, .focus = false, .focus_within = true },
        .{ .tag = "button", .attributes = &attrs, .html_type_values = .folded, .focus = null, .focus_within = false },
        .{ .tag = "button", .attributes = &attrs, .html_type_values = .folded, .focus = false, .focus_within = null },
        .{ .tag = "button", .attributes = &.{.{ .name = "type", .value = "submit" }}, .html_type_values = .folded, .focus = false, .focus_within = false },
        .{ .tag = "button", .attributes = &.{.{ .name = "type", .value = "reset" }}, .html_type_values = .folded, .focus = false, .focus_within = false },
        .{ .tag = "button", .attributes = &.{ .{ .name = "type", .value = "button" }, .{ .name = "form", .value = "late" } }, .html_type_values = .folded, .focus = false, .focus_within = false },
        .{ .tag = "button", .html_type_values = .folded, .focus = false, .focus_within = false },
    }) |unsafe| {
        var owner = admitted;
        owner.element = unsafe;
        try std.testing.expect(provesTransparent(style, owner) == null);
    }
    var owner = admitted;
    owner.fresh_focus_and_pointer = false;
    try std.testing.expect(provesTransparent(style, owner) == null);
    owner = admitted;
    owner.no_generated_content = false;
    try std.testing.expect(provesTransparent(style, owner) == null);
    owner = admitted;
    owner.explicit_selector_authority = false;
    try std.testing.expect(provesTransparent(style, owner) == null);
    var unproved = style;
    unproved.borders = null;
    try std.testing.expect(provesTransparent(unproved, admitted) == null);
    unproved = style;
    unproved.background_color = null;
    try std.testing.expect(provesTransparent(unproved, admitted) == null);
    unproved = style;
    unproved.animation_effect = .possible;
    try std.testing.expect(provesTransparent(unproved, admitted) == null);
    unproved = style;
    unproved.visibility = .hidden;
    try std.testing.expect(provesTransparent(unproved, admitted) == null);
}
