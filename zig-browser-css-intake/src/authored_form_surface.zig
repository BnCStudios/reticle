//! Narrow initial layout for plain author-painted HTML form rows.
//! No form event, focus, live value, submission, or transport authority.
const std = @import("std");
const cascade = @import("cascade");

pub const Role = enum { other, form, label, text_input, submit_button };

fn eq(left: []const u8, right: []const u8) bool {
    return std.ascii.eqlIgnoreCase(left, right);
}

fn positivePixel(length: anytype) bool {
    return if (length) |value| switch (value) {
        .px => |v| v > 0,
        else => false,
    } else false;
}

pub fn classify(element: anytype, style: cascade.Style, under_form: bool) Role {
    if (style.display != .block or (style.position orelse .static) != .static)
        return .other;
    if (eq(element.tag, "form")) {
        return if (under_form) .other else .form;
    }
    if (!under_form) return .other;
    if (eq(element.tag, "label")) return .label;

    const input = eq(element.tag, "input");
    const button = eq(element.tag, "button");
    if ((!input and !button) or element.disabled or
        style.appearance != .none or style.box_sizing != .border_box or
        !positivePixel(style.width) or !positivePixel(style.height) or
        style.background_color == null or style.color == null or
        style.padding_top == null or style.padding_right == null or
        style.padding_bottom == null or style.padding_left == null or
        style.margin_top == null or style.margin_right == null or
        style.margin_bottom == null or style.margin_left == null or
        style.hasCornerPaint())
        return .other;
    var type_seen = false;
    for (element.attributes) |attribute| {
        const name = attribute.name;
        if (eq(name, "type")) {
            if (type_seen or !eq(attribute.value, if (input) "text" else "submit"))
                return .other;
            type_seen = true;
        } else if (eq(name, "id") or eq(name, "class") or eq(name, "name")) {
            continue;
        } else if (input and eq(name, "required")) {
            continue;
        } else if (eq(name, "value") and (!input or attribute.value.len == 0)) {
            continue;
        } else {
            return .other;
        }
    }
    if (!type_seen) return .other;
    return if (input) .text_input else .submit_button;
}
