//! Parser-time selection for customizable selects. Single selects copy the
//! selected option's children when it closes. Multiple selects copy the list
//! of options once, when the select closes.
const std = @import("std");
const document = @import("document.zig");
const Attribute = @import("tokenizer.zig").Attribute;
const Builder = @import("tree_builder.zig").Builder;
const NodeId = document.NodeId;
const none = document.none;
const Error = document.Error;
const eql = std.mem.eql;

pub const Select = struct {
    id: NodeId,
    multiple: bool,
    default_first: bool,
    selected: NodeId = none,
    pending: bool = false,
    options: std.ArrayList(NodeId) = .empty,
    targets: std.ArrayList(Target) = .empty,
};

// A clone can be deeper than the original option, e.g. inside a button.
const Target = struct { id: NodeId, depth: usize, shadow_depth: usize };

// A missing or invalid size defaults to one for a single select. HTML
// integer parsing accepts leading whitespace, a plus sign and trailing junk.
fn displaySizeOne(size: ?[]const u8) bool {
    var digits = std.mem.trimStart(u8, size orelse return true, " \n\r\t\x0c");
    if (digits.len > 0 and digits[0] == '+') digits = digits[1..];
    var end: usize = 0;
    while (end < digits.len and std.ascii.isDigit(digits[end])) end += 1;
    return end == 0 or eql(u8, std.mem.trimStart(u8, digits[0..end], "0"), "1");
}

const Owner = struct { select: NodeId, group: NodeId };

/// HTML's "get the nearest ancestor select". The cloned options themselves
/// are outside the select's list of options.
pub fn optionOwner(doc: *const document.Document, id: NodeId) ?Owner {
    var group = none;
    var ancestor = doc.get(id).parent;
    while (ancestor != none) : (ancestor = doc.get(ancestor).parent) {
        const tag = doc.get(ancestor).htmlTag();
        if (eql(u8, tag, "select")) return .{ .select = ancestor, .group = group };
        if (eql(u8, tag, "option") or eql(u8, tag, "selectedcontent") or
            eql(u8, tag, "datalist") or eql(u8, tag, "hr")) return null;
        if (eql(u8, tag, "optgroup")) {
            if (group != none) return null;
            group = ancestor;
        }
    }
    return null;
}

fn enabledTarget(doc: *const document.Document, id: NodeId, select: NodeId) bool {
    var found = false;
    var ancestor = doc.get(id).parent;
    while (ancestor != none) : (ancestor = doc.get(ancestor).parent) {
        const tag = doc.get(ancestor).htmlTag();
        if (eql(u8, tag, "option") or eql(u8, tag, "selectedcontent")) return false;
        if (eql(u8, tag, "select")) {
            if (ancestor != select) return false;
            found = true;
        }
    }
    return found;
}

pub fn inserted(b: *Builder, id: NodeId, tag: []const u8) Error!void {
    const doc = b.doc;
    if (eql(u8, tag, "select")) {
        return b.selects.append(b.arenaAlloc(), .{
            .id = id,
            .multiple = doc.hasAttr(id, "multiple"),
            .default_first = displaySizeOne(doc.getAttr(id, "size")),
        });
    }
    const select = &b.selects.items[b.selects.items.len - 1];
    if (eql(u8, tag, "selectedcontent")) {
        if (!enabledTarget(doc, id, select.id)) return;
        const target = Target{ .id = id, .depth = b.stack.items.len, .shadow_depth = b.shadow_depth };
        try select.targets.append(b.arenaAlloc(), target);
        if (select.selected != none and !select.pending) try cloneChildren(b, select.selected, target);
    } else if (eql(u8, tag, "option")) {
        const owner = optionOwner(doc, id) orelse return;
        if (owner.select != select.id) return;
        if (select.multiple) return select.options.append(b.arenaAlloc(), id);
        if (!doc.hasAttr(id, "selected") and
            (select.selected != none or !select.default_first or doc.hasAttr(id, "disabled") or
                doc.hasAttr(owner.group, "disabled"))) return;

        // The last explicitly selected option wins, even if disabled.
        select.selected = id;
        select.pending = true;
        for (select.targets.items) |target| clear(doc, target.id);
    }
}

pub fn finishClosed(b: *Builder, eof: bool) Error!void {
    while (b.selects.items.len != 0) {
        const select = &b.selects.items[b.selects.items.len - 1];
        if (select.pending and (eof or b.stackIndexOf(select.selected) == null)) {
            for (select.targets.items) |target| try cloneChildren(b, select.selected, target);
            select.pending = false;
        }
        if (!eof and b.stackIndexOf(select.id) != null) return;
        if (select.multiple) {
            for (select.targets.items) |target| {
                clear(b.doc, target.id);
                for (select.options.items) |option| try cloneNode(b, option, target);
            }
        }
        _ = b.selects.pop();
    }
}

fn clear(doc: *document.Document, target: NodeId) void {
    while (doc.get(target).first_child != none) doc.detachNode(doc.get(target).first_child);
}

fn cloneChildren(b: *Builder, from: NodeId, to: Target) Error!void {
    var child = b.doc.get(from).first_child;
    while (child != none) : (child = b.doc.get(child).next_sibling) {
        try cloneNode(b, child, to);
    }
}

fn cloneNode(b: *Builder, from: NodeId, to: Target) Error!void {
    const doc = b.doc;
    // Take a value copy before growing the node array.
    const source = doc.get(from).*;
    const tag = source.htmlTag();
    if (eql(u8, tag, "script") or eql(u8, tag, "frame") or eql(u8, tag, "iframe") or
        eql(u8, tag, "embed") or eql(u8, tag, "object") or
        doc.isElementInNs(from, .svg, "script")) return;
    if (source.kind == .element and to.depth >= b.limits.max_depth) return error.MaxDepthExceeded;
    const content = if (source.template_content != none)
        try b.createNode(.{ .kind = .document_fragment })
    else
        none;
    const id = try b.createNode(.{
        .kind = source.kind,
        .namespace = source.namespace,
        .tag = source.tag,
        .attrs = try b.arenaAlloc().dupe(Attribute, source.attrs),
        .text = source.text,
        .self_closing = source.self_closing,
        .template_content = content,
    });
    if (doc.namespaces.get(from)) |ns| try doc.namespaces.put(b.arenaAlloc(), id, ns);
    doc.appendChild(to.id, id);
    if (source.kind != .element) return;
    const parent = if (content != none) content else id;
    try cloneChildren(b, if (content != none) source.template_content else from, .{
        .id = parent,
        .depth = to.depth + 1,
        .shadow_depth = to.shadow_depth,
    });

    if (source.shadow_root == none) return;
    const root = doc.get(source.shadow_root).*;
    if (!root.shadow_clonable) return;
    if (to.shadow_depth >= b.limits.max_shadow_depth) return error.MaxShadowDepthExceeded;
    const shadow = try b.createNode(.{
        .kind = .shadow_root,
        .shadow_host = id,
        .shadow_mode = root.shadow_mode,
        .shadow_clonable = true,
        .shadow_serializable = root.shadow_serializable,
        .shadow_delegates_focus = root.shadow_delegates_focus,
    });
    doc.getMut(id).shadow_root = shadow;
    if (doc.changes) |changes| changes.note(.{ .shadow = .{ .host = id, .root = shadow } });
    try cloneChildren(b, source.shadow_root, .{
        .id = shadow,
        .depth = to.depth + 2,
        .shadow_depth = to.shadow_depth + 1,
    });
}
