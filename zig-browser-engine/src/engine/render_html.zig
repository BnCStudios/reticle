const std = @import("std");
const html_mod = @import("html");
const dom_runtime_mod = @import("dom_runtime");
const computed_style = @import("../computed_style.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const InputType = dom_runtime_mod.input_value.Type;

pub const max_serialize_bytes: usize = 16 << 20;

/// Names each element's live node in the serialized page.
pub const node_id_attribute = "data-zbe-nid";
/// Says what the style attribute beside it sets, where that is not its text.
pub const style_attribute = "data-zbe-style";

/// Says which picture an `<img>` or `<iframe>` shows. Without one it is empty.
pub const picture_attribute = "data-zbe-image";

const own_attributes = [_][]const u8{ node_id_attribute, style_attribute, picture_attribute };

fn isOwn(name: []const u8) bool {
    for (own_attributes) |own| if (std.ascii.eqlIgnoreCase(name, own)) return true;
    return false;
}

/// What elements have loaded, by their number.
const Files = struct {
    /// Null when no policy forbids any.
    styles: ?*const computed_style.StyleDecisions,
    pictures: *const std.AutoHashMapUnmanaged(NodeId, usize),
};

/// The document as HTML. Each element has the number of its node, and form controls have the state
/// that people see.
pub fn serializeDomForRender(allocator: std.mem.Allocator, doc: *const Dom) ![]u8 {
    return serialize(allocator, doc, null);
}

pub fn serializeWithFiles(allocator: std.mem.Allocator, doc: *const Dom, files: Files) ![]u8 {
    return serialize(allocator, doc, files);
}

fn serialize(allocator: std.mem.Allocator, doc: *const Dom, files: ?Files) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (doc.root != none) try serializeNodeRec(allocator, doc, doc.root, &out, 0, files);
    return out.toOwnedSlice(allocator);
}

fn serializeNodeRec(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    id: NodeId,
    out: *std.ArrayList(u8),
    depth: usize,
    files: ?Files,
) !void {
    if (depth > doc.limits.max_depth) return;
    if (out.items.len >= max_serialize_bytes) return error.SerializeLimitExceeded;

    const n = doc.get(id) orelse return;
    switch (n.kind) {
        .document => {
            var child = n.first_child;
            while (child != none) {
                try serializeNodeRec(allocator, doc, child, out, depth + 1, files);
                child = doc.nodes.at(child).next_sibling;
            }
        },
        .doctype => {
            try out.appendSlice(allocator, "<!doctype html>");
        },
        .text => {
            try appendEscapedText(allocator, out, n.text);
        },
        .comment, .processing_instruction => {},
        .element => {
            // Skip <script> content when serializing for visual layout/rendering.
            if (std.mem.eql(u8, n.tag, "script")) return;

            try out.append(allocator, '<');
            try out.appendSlice(allocator, n.tag);

            // Stamp internal node id for 1-to-1 hit-test mapping.
            var id_buf: [24]u8 = undefined;
            const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{id}) catch unreachable;
            try out.appendSlice(allocator, " data-zbe-nid=\"");
            try out.appendSlice(allocator, id_str);
            try out.append(allocator, '"');

            const has_picture = std.ascii.eqlIgnoreCase(n.tag, "img") or std.mem.eql(u8, n.tag, "iframe");
            const is_textarea = std.mem.eql(u8, n.tag, "textarea");
            // A field may show something else than its attribute says, such as nothing for no number.
            const kind = InputType.of(doc, id);
            const shows_text = kind != null and kind.?.hasOwnValue() and (n.form_state.value != null or doc.hasAttribute(id, "value"));
            const shown = if (shows_text) try dom_runtime_mod.forms.getText(doc, allocator, id) else null;
            defer if (shown) |text| allocator.free(text);
            const has_live_checked = n.form_state.checked != null;

            if (n.rare.get(.style)) |css| {
                try out.appendSlice(allocator, " " ++ style_attribute ++ "=\"");
                try appendEscapedAttr(allocator, out, css);
                try out.append(allocator, '"');
            }

            if (has_picture) if (files) |f| try appendNumber(allocator, out, picture_attribute, f.pictures.get(id));

            for (n.attrs.items) |a| {
                if (isOwn(a.name)) continue;
                if (shown != null and std.ascii.eqlIgnoreCase(a.name, "value")) continue;
                if (has_live_checked and std.ascii.eqlIgnoreCase(a.name, "checked")) continue;
                try out.append(allocator, ' ');
                try out.appendSlice(allocator, a.name);
                try out.appendSlice(allocator, "=\"");
                try appendEscapedAttr(allocator, out, a.value);
                try out.append(allocator, '"');
            }

            if (shown) |v| {
                try out.appendSlice(allocator, " value=\"");
                try appendEscapedAttr(allocator, out, v);
                try out.append(allocator, '"');
            }
            if (n.form_state.checked) |chk| {
                if (chk) try out.appendSlice(allocator, " checked=\"\"");
            }

            try out.append(allocator, '>');

            if (!html_mod.tree.isVoidElement(n.tag)) {
                if (std.mem.eql(u8, n.tag, "style")) {
                    // Emit raw CSS text inside <style> without HTML entity escaping.
                    const applies = computed_style.styleApplies(if (files) |f| f.styles else null, id);
                    var child = if (applies) n.first_child else none;
                    while (child != none) {
                        const cn = doc.get(child) orelse break;
                        if (cn.kind == .text) try out.appendSlice(allocator, cn.text);
                        child = cn.next_sibling;
                    }
                } else {
                    // The parser drops a line feed here, so that the first one of the text stays.
                    if (is_textarea or std.mem.eql(u8, n.tag, "pre") or std.mem.eql(u8, n.tag, "listing")) try out.append(allocator, '\n');
                    const live_text = if (is_textarea) n.form_state.value else null;
                    if (live_text) |text| try appendEscapedText(allocator, out, text);
                    var child = if (live_text == null) n.first_child else none;
                    while (child != none) {
                        try serializeNodeRec(allocator, doc, child, out, depth + 1, files);
                        child = doc.nodes.at(child).next_sibling;
                    }
                }
                try out.appendSlice(allocator, "</");
                try out.appendSlice(allocator, n.tag);
                try out.append(allocator, '>');
            }
        },
    }
}

fn appendNumber(allocator: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8, number: ?usize) !void {
    var buf: [64]u8 = undefined;
    const text = if (number) |n| std.fmt.bufPrint(&buf, " {s}=\"{d}\"", .{ name, n }) catch unreachable else std.fmt.bufPrint(&buf, " {s}=\"\"", .{name}) catch unreachable;
    try out.appendSlice(allocator, text);
}

fn appendEscapedText(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}

fn appendEscapedAttr(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '"' => try out.appendSlice(allocator, "&quot;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}
