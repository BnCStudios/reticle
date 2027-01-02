//! Parser-time selection for customizable selects. Single selects copy the
//! selected option's children when it closes. Multiple selects copy the list
//! of options once, when the select closes.
const std = @import("std");
const document = @import("document.zig");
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
    targets: std.ArrayList(Target) = .empty,
    // A new target can have author content. Until we copy again only the
    // newly appended suffix needs clearing, even for interleaved empty options.
    empty_prefix: usize = 0,
    // A target after its option can receive author content after we skip it.
    skipped_from: ?usize = null,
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

fn excludesOptions(tag: []const u8) bool {
    return eql(u8, tag, "option") or eql(u8, tag, "selectedcontent") or
        eql(u8, tag, "datalist") or eql(u8, tag, "hr");
}

/// HTML's list of options, in tree order. The group is the returned option's
/// enclosing optgroup, or none. Never descend into a second group.
pub const SelectOptions = struct {
    select: NodeId,
    group: NodeId = none,
    at: NodeId = none,

    pub fn next(self: *SelectOptions, doc: *const document.Document) ?NodeId {
        var id = if (self.at == none) doc.get(self.select).first_child else self.afterSubtree(doc, self.at);
        while (id != none) {
            const node = doc.get(id);
            const tag = node.htmlTag();
            if (eql(u8, tag, "option")) {
                self.at = id;
                return id;
            }
            const group = eql(u8, tag, "optgroup");
            if (node.first_child != none and !eql(u8, tag, "select") and
                !excludesOptions(tag) and (!group or self.group == none))
            {
                if (group) self.group = id;
                id = node.first_child;
            } else {
                id = self.afterSubtree(doc, id);
            }
        }
        self.at = self.select;
        return null;
    }

    fn afterSubtree(self: *SelectOptions, doc: *const document.Document, from: NodeId) NodeId {
        var id = from;
        while (id != self.select) : (id = doc.get(id).parent) {
            if (id == self.group) self.group = none;
            const sibling = doc.get(id).next_sibling;
            if (sibling != none) return sibling;
        }
        return none;
    }
};

/// HTML's "get the nearest ancestor select". The cloned options themselves
/// are outside the select's list of options.
fn optionOwner(doc: *const document.Document, id: NodeId) ?Owner {
    var group = none;
    var ancestor = doc.get(id).parent;
    while (ancestor != none) : (ancestor = doc.get(ancestor).parent) {
        const tag = doc.get(ancestor).htmlTag();
        if (eql(u8, tag, "select")) return .{ .select = ancestor, .group = group };
        if (excludesOptions(tag)) return null;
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
        if (select.selected != none and !select.pending and select.skipped_from == null) {
            if (try copyTargets(b, select.selected, &.{target}, .children) == 0)
                select.skipped_from = select.targets.items.len - 1;
        }
    } else if (!select.multiple and eql(u8, tag, "option")) {
        const owner = optionOwner(doc, id) orelse return;
        if (owner.select != select.id) return;
        if (!doc.hasAttr(id, "selected") and
            (select.selected != none or !select.default_first or doc.hasAttr(id, "disabled") or
                doc.hasAttr(owner.group, "disabled"))) return;

        // The last explicitly selected option wins, even if disabled.
        select.selected = id;
        select.pending = true;
        for (select.targets.items[select.empty_prefix..]) |target| clear(doc, target.id);
        select.empty_prefix = select.targets.items.len;
    }
}

pub fn finishClosed(b: *Builder, eof: bool) Error!void {
    while (b.selects.items.len != 0) {
        const select = &b.selects.items[b.selects.items.len - 1];
        if (select.pending and (eof or b.stackIndexOf(select.selected) == null)) {
            if (b.doc.get(select.selected).first_child != none) {
                const copied = try copyTargets(b, select.selected, select.targets.items, .children);
                if (copied != 0) select.empty_prefix = 0;
            }
            select.pending = false;
        }
        if (!eof and b.stackIndexOf(select.id) != null) return;
        if (select.skipped_from) |start| {
            for (select.targets.items[start..]) |target| clear(b.doc, target.id);
        }
        if (select.multiple and select.targets.items.len != 0) {
            for (select.targets.items) |target| clear(b.doc, target.id);
            // Foster parenting can change the order. Walk the finished tree
            // once, skipping the selectedcontent subtrees being populated.
            var options: SelectOptions = .{ .select = select.id };
            while (options.next(b.doc)) |option| {
                const copied = try copyTargets(b, option, select.targets.items, .option);
                if (copied != select.targets.items.len) {
                    // Only targets that received the last option have a complete list.
                    const complete = if (options.next(b.doc) == null) copied else 0;
                    for (select.targets.items[complete..]) |target| clear(b.doc, target.id);
                    break;
                }
            }
        }
        _ = b.selects.pop();
    }
}

fn clear(doc: *document.Document, target: NodeId) void {
    while (doc.get(target).first_child != none) doc.detachNode(doc.get(target).first_child);
}

/// Return the number of targets that received the entire copy.
fn copyTargets(b: *Builder, from: NodeId, targets: []const Target, what: enum { children, option }) Error!usize {
    if (b.limits.soft_stop_clones and (b.clone_visits >= b.limits.max_nodes or b.limits.max_clone_bytes == 0)) return 0;
    for (targets, 0..) |target, i| {
        const copy = switch (what) {
            .children => cloneChildren(b, from, target),
            .option => cloneNode(b, from, target),
        };
        copy catch |err| {
            if (!b.limits.soft_stop_clones) return err;
            switch (err) {
                error.TooManyNodes, error.TooManyAttributes, error.OutputTooLarge => {},
                else => return err,
            }
            // Exhaust the visit budget too, so later selections cannot resume copying.
            b.clone_visits = b.limits.max_nodes;
            clear(b.doc, target.id);
            return i;
        };
    }
    return targets.len;
}

fn cloneChildren(b: *Builder, from: NodeId, to: Target) Error!void {
    var child = b.doc.get(from).first_child;
    while (child != none) : (child = b.doc.get(child).next_sibling) {
        try cloneNode(b, child, to);
    }
}

fn cloneNode(b: *Builder, from: NodeId, to: Target) Error!void {
    if (b.clone_visits >= b.limits.max_nodes) return error.TooManyNodes;
    b.clone_visits += 1;
    const doc = b.doc;
    // Take a value copy before growing the node array.
    const source = doc.get(from).*;
    const tag = source.htmlTag();
    if (eql(u8, tag, "script") or eql(u8, tag, "frame") or eql(u8, tag, "iframe") or
        eql(u8, tag, "embed") or eql(u8, tag, "object") or
        doc.isElementInNs(from, .svg, "script")) return;
    if (source.kind == .element and to.depth >= b.limits.max_depth) return error.MaxDepthExceeded;

    // The live DOM duplicates these slices. Charge even copies that a later
    // selection detaches, since they remain in the parsed node array.
    if (source.attrs.len > b.limits.max_clone_attrs - b.clone_attrs) return error.TooManyAttributes;
    b.clone_attrs += source.attrs.len;
    var bytes = source.tag.len +| source.text.len;
    for (source.attrs) |attr| bytes +|= attr.name.len +| attr.value.len;
    if (bytes > b.limits.max_clone_bytes - b.clone_bytes) return error.OutputTooLarge;
    b.clone_bytes += bytes;

    const content = if (source.template_content != none)
        try b.createNode(.{ .kind = .document_fragment })
    else
        none;
    const id = try b.createNode(.{
        .kind = source.kind,
        .namespace = source.namespace,
        .tag = source.tag,
        .attrs = source.attrs,
        .text = source.text,
        .self_closing = source.self_closing,
        .is_selectedcontent_clone = true,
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
