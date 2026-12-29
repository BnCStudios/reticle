//! The directionality of HTML elements: what `dir` says, or the first letter of what is in them.

const std = @import("std");
const css_mod = @import("css");
const font_mod = @import("font");
const html_mod = @import("html");

const Direction = css_mod.selector.Direction;

/// A document for `of`.
pub const DocumentView = struct {
    doc: *const html_mod.Document,

    pub fn get(self: DocumentView, id: u32) ?*const html_mod.tree.Node {
        return if (id < self.doc.nodes.items.len) self.doc.get(id) else null;
    }

    pub fn tagOf(self: DocumentView, id: u32) []const u8 {
        return self.doc.get(id).htmlTag();
    }

    pub fn attribute(self: DocumentView, id: u32, name: []const u8) ?[]const u8 {
        return self.doc.getAttr(id, name);
    }

    /// What a field shows, if that is neither its attribute nor its text.
    pub fn ownValue(_: DocumentView, _: u32) ?[]const u8 {
        return null;
    }
};

const State = enum { ltr, rtl, auto };

fn stateOf(view: anytype, id: u32) ?State {
    const said = view.attribute(id, "dir") orelse return null;
    for (std.enums.values(State)) |state| if (std.ascii.eqlIgnoreCase(said, @tagName(state))) return state;
    return null;
}

/// Null for an element that is like what is around it.
pub fn of(view: anytype, id: u32) ?Direction {
    const tag = view.tagOf(id);
    if (tag.len == 0) return null;
    if (stateOf(view, id)) |state| switch (state) {
        .ltr => return .ltr,
        .rtl => return .rtl,
        .auto => {},
    } else if (!std.mem.eql(u8, tag, "bdi")) return null;
    if (std.mem.eql(u8, tag, "input")) {
        const type_name = view.attribute(id, "type") orelse "text";
        for ([_][]const u8{ "checkbox", "radio", "image", "file", "range", "color", "number", "date", "time", "datetime-local", "month", "week" }) |other| {
            if (std.ascii.eqlIgnoreCase(type_name, other)) return .ltr;
        }
        return ofText(view.ownValue(id) orelse view.attribute(id, "value") orelse "") orelse .ltr;
    }
    if (view.ownValue(id)) |value| return ofText(value) orelse .ltr;
    return ofContent(view, id) orelse .ltr;
}

fn ofText(text: []const u8) ?Direction {
    return switch (font_mod.bidi.ofFirstLetter(text) orelse return null) {
        .left_to_right => .ltr,
        .right_to_left => .rtl,
    };
}

/// That of the first letter which no element inside keeps to itself.
fn ofContent(view: anytype, id: u32) ?Direction {
    var cur = view.get(id).?.first_child;
    while (view.get(cur)) |n| {
        if (n.kind == .text) if (ofText(n.text)) |direction| return direction;
        if (n.kind == .element and view.get(n.first_child) != null and !keepsText(view, cur)) {
            cur = n.first_child;
            continue;
        }
        var last = n;
        while (view.get(last.next_sibling) == null) {
            if (last.parent == id) return null;
            last = view.get(last.parent) orelse return null;
        }
        cur = last.next_sibling;
    }
    return null;
}

fn keepsText(view: anytype, id: u32) bool {
    const tag = view.tagOf(id);
    if (tag.len == 0) return false;
    for ([_][]const u8{ "bdi", "script", "style", "textarea" }) |other| if (std.mem.eql(u8, tag, other)) return true;
    return stateOf(view, id) != null;
}
