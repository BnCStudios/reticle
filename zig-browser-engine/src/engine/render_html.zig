const std = @import("std");
const html_mod = @import("html");
const storage_mod = @import("storage");
const dom_runtime_mod = @import("dom_runtime");
const computed_style = @import("../computed_style.zig");
const security_mod = @import("../security.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const InputType = dom_runtime_mod.input_value.Type;

pub const max_serialize_bytes: usize = 4 * 1024 * 1024;

/// Names each element's live node in the serialized page.
pub const node_id_attribute = "data-zbe-nid";
/// Says what the style attribute beside it sets, where that is not its text.
pub const style_attribute = "data-zbe-style";

/// Serializes a live `dom_runtime_mod.Dom` into HTML for `render_mod`, stamping
/// `data-zbe-nid="<id>"` on each element for exact hit-test-to-DOM mapping and
/// reflecting live `form_state` values/checked attributes.
const RenderCspFilter = struct {
    current_url: []const u8,
    current_origin: *const storage_mod.Origin,
    csp: *const storage_mod.policy.CspList,
    styles: *const computed_style.StyleDecisions,
};

pub fn serializeDomForRender(allocator: std.mem.Allocator, doc: *const Dom) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (doc.root != none) {
        try serializeNodeRec(allocator, doc, doc.root, &out, 0, null);
    }
    return out.toOwnedSlice(allocator);
}

pub fn serializeDomForRenderFiltered(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    current_url: []const u8,
    current_origin: *const storage_mod.Origin,
    csp: ?*const storage_mod.policy.CspList,
    styles: ?*const computed_style.StyleDecisions,
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const filter: ?RenderCspFilter = if (csp) |c| .{
        .current_url = current_url,
        .current_origin = current_origin,
        .csp = c,
        .styles = styles.?,
    } else null;
    if (doc.root != none) {
        try serializeNodeRec(allocator, doc, doc.root, &out, 0, filter);
    }
    return out.toOwnedSlice(allocator);
}

fn serializeNodeRec(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    id: NodeId,
    out: *std.ArrayList(u8),
    depth: usize,
    csp_filter: ?RenderCspFilter,
) !void {
    if (depth > doc.limits.max_depth) return;
    if (out.items.len >= max_serialize_bytes) return error.SerializeLimitExceeded;

    const n = doc.get(id) orelse return;
    switch (n.kind) {
        .document => {
            var child = n.first_child;
            while (child != none) {
                try serializeNodeRec(allocator, doc, child, out, depth + 1, csp_filter);
                child = doc.nodes.items[child].next_sibling;
            }
        },
        .doctype => {
            try out.appendSlice(allocator, "<!doctype html>");
        },
        .text => {
            try appendEscapedText(allocator, out, n.text);
        },
        .comment => {},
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

            const is_img = std.ascii.eqlIgnoreCase(n.tag, "img");
            const is_textarea = std.mem.eql(u8, n.tag, "textarea");
            // A field may show something else than its attribute says, such as nothing for no number.
            const kind = InputType.of(doc, id);
            const shows_text = kind != null and kind.?.hasOwnValue() and (n.form_state.value != null or doc.hasAttribute(id, "value"));
            const shown = if (shows_text) try dom_runtime_mod.forms.getText(doc, allocator, id) else null;
            defer if (shown) |text| allocator.free(text);
            const has_live_checked = n.form_state.checked != null;

            if (n.style_text) |css| {
                try out.appendSlice(allocator, " " ++ style_attribute ++ "=\"");
                try appendEscapedAttr(allocator, out, css);
                try out.append(allocator, '"');
            }

            for (n.attrs.items) |a| {
                if (std.ascii.eqlIgnoreCase(a.name, node_id_attribute) or std.ascii.eqlIgnoreCase(a.name, style_attribute)) continue;
                if (shown != null and std.ascii.eqlIgnoreCase(a.name, "value")) continue;
                if (has_live_checked and std.ascii.eqlIgnoreCase(a.name, "checked")) continue;
                if (is_img and std.ascii.eqlIgnoreCase(a.name, "src")) {
                    if (csp_filter) |f| {
                        const resolved = try security_mod.resolveUrlAlloc(allocator, f.current_url, a.value);
                        defer allocator.free(resolved);
                        if (!f.csp.allows(.img_src, f.current_origin, resolved, null)) {
                            continue;
                        }
                    }
                }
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
                    const applies = computed_style.styleApplies(if (csp_filter) |f| f.styles else null, id);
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
                        try serializeNodeRec(allocator, doc, child, out, depth + 1, csp_filter);
                        child = doc.nodes.items[child].next_sibling;
                    }
                }
                try out.appendSlice(allocator, "</");
                try out.appendSlice(allocator, n.tag);
                try out.append(allocator, '>');
            }
        },
    }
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
