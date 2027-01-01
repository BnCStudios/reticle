const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");
const selectedcontent = @import("tree_selectedcontent.zig");

const NodeId = document.NodeId;
const none = document.none;
const Error = document.Error;
const ShadowRootMode = document.ShadowRootMode;
const isValidShadowHostTag = elements.isValidShadowHostTag;
const isTableSection = elements.isTableSection;
const Builder = tree_builder.Builder;

const InsertLocation = struct {
    parent: NodeId,
    before: NodeId = none,
};

pub fn appropriateInsertionLocation(self: *Builder, override_target: ?NodeId) InsertLocation {
    const target = override_target orelse self.current();
    if (target == self.doc.root) {
        return .{ .parent = self.doc.root };
    }
    const target_node = self.doc.get(target);
    if (self.foster_parenting and target_node.kind == .element and target_node.namespace == .html and
        (std.mem.eql(u8, target_node.tag, "table") or
            isTableSection(target_node.tag) or
            std.mem.eql(u8, target_node.tag, "tr")))
    {
        const last_template_idx = self.findOpenHtmlIndex("template");
        const last_table_idx = self.findOpenHtmlIndex("table");
        if (last_template_idx != null and (last_table_idx == null or last_template_idx.? > last_table_idx.?)) {
            const tmpl_id = self.stack.items[last_template_idx.?];
            const parent = self.doc.templateContent(tmpl_id) orelse tmpl_id;
            return .{ .parent = parent };
        }
        if (last_table_idx == null) {
            const first = if (self.stack.items.len > 0) self.stack.items[0] else self.doc.root;
            return .{ .parent = first };
        }
        const table_id = self.stack.items[last_table_idx.?];
        const table_parent = self.doc.get(table_id).parent;
        if (table_parent != none) {
            return .{ .parent = table_parent, .before = table_id };
        }
        if (last_table_idx.? > 0) {
            const prev_id = self.stack.items[last_table_idx.? - 1];
            const parent = self.doc.templateContent(prev_id) orelse prev_id;
            return .{ .parent = parent };
        }
        return .{ .parent = self.doc.root };
    }

    if (target_node.kind == .element and target_node.namespace == .html and
        target_node.template_content != none)
    {
        return .{ .parent = target_node.template_content };
    }
    return .{ .parent = target };
}

pub fn insertNodeAt(self: *Builder, loc: InsertLocation, child_id: NodeId) void {
    if (loc.before != none) {
        self.doc.insertBefore(loc.parent, child_id, loc.before);
    } else {
        self.doc.appendChild(loc.parent, child_id);
    }
}

pub fn insertTextAt(self: *Builder, loc: InsertLocation, data: []const u8) Error!void {
    if (data.len == 0) return;
    if (loc.parent == self.doc.root) return;
    const prev_id = if (loc.before != none)
        self.doc.get(loc.before).prev_sibling
    else
        self.doc.get(loc.parent).last_child;

    if (prev_id != none) {
        const prev_node = self.doc.getMut(prev_id);
        if (prev_node.kind == .text) {
            if (self.doc.changes) |changes| {
                changes.note(.{ .text = .{ .node = prev_id, .at = .{ .parent = loc.parent, .before = loc.before }, .data = try self.arenaAlloc().dupe(u8, data) } });
                // Keep the complete text of options for copying into selectedcontent.
                if (self.selects.items.len == 0) return;
            }
            const old_len = prev_node.text.len;
            const new_len = old_len + data.len;
            var buffer: []u8 = self.text_buffers.get(prev_id) orelse &.{};
            if (new_len > buffer.len) {
                // Doubling bounds the sum of all prefixes retained by the document arena.
                buffer = try self.arenaAlloc().alloc(u8, @max(new_len, old_len *| 2));
                @memcpy(buffer[0..old_len], prev_node.text);
                try self.text_buffers.put(self.arenaAlloc(), prev_id, buffer);
            }
            @memcpy(buffer[old_len..new_len], data);
            prev_node.text = buffer[0..new_len];
            return;
        }
    }

    const owned = try self.arenaAlloc().dupe(u8, data);
    const id = try self.createNode(.{ .kind = .text, .text = owned });
    if (self.doc.changes) |changes| {
        self.doc.changes = null;
        defer self.doc.changes = changes;
        changes.note(.{ .text = .{ .node = id, .at = .{ .parent = loc.parent, .before = loc.before }, .data = owned } });
        return self.insertNodeAt(loc, id);
    }
    self.insertNodeAt(loc, id);
}

pub fn insertMiscAt(self: *Builder, loc: InsertLocation, tok: tokenizer.Token) Error!void {
    const id = switch (tok) {
        .comment => |data| try self.createNode(.{ .kind = .comment, .text = data }),
        .processing_instruction => |pi| try self.createNode(.{ .kind = .processing_instruction, .tag = pi.target, .text = pi.data }),
        else => unreachable,
    };
    self.insertNodeAt(loc, id);
}

pub fn withoutNulls(self: *Builder, data: []const u8) Error![]const u8 {
    if (std.mem.indexOfScalar(u8, data, 0) == null) return data;
    return std.mem.replaceOwned(u8, self.arenaAlloc(), data, "\x00", "");
}

fn parseShadowRootModeAttr(attrs: []const tokenizer.Attribute) ?ShadowRootMode {
    for (attrs) |a| {
        if (std.mem.eql(u8, a.name, "shadowrootmode")) {
            if (std.ascii.eqlIgnoreCase(a.value, "open")) return .open;
            if (std.ascii.eqlIgnoreCase(a.value, "closed")) return .closed;
            return null;
        }
    }
    return null;
}

fn hasAttrInSlice(attrs: []const tokenizer.Attribute, name: []const u8) bool {
    for (attrs) |a| {
        if (std.mem.eql(u8, a.name, name)) return true;
    }
    return false;
}

pub fn closeTemplateElement(self: *Builder) void {
    while (self.stack.items.len > 0) {
        const popped = self.stack.pop().?;
        if (self.doc.isElementInNs(popped, .html, "template")) {
            const tmpl = self.doc.getMut(popped);
            if (tmpl.is_declarative_shadow) {
                tmpl.is_declarative_shadow = false;
                tmpl.template_content = none;
                if (self.shadow_depth > 0) self.shadow_depth -= 1;
                self.doc.detachNode(popped);
            }
            return;
        }
    }
}

pub fn insertHtmlElement(self: *Builder, tag: []const u8, attrs: []tokenizer.Attribute, self_closing: bool) Error!NodeId {
    const loc = self.appropriateInsertionLocation(null);
    var template_frag: NodeId = none;
    var is_dsd = false;
    if (std.mem.eql(u8, tag, "template")) {
        if (parseShadowRootModeAttr(attrs)) |sr_mode| {
            const host_id = loc.parent;
            const host_valid = host_id != none and host_id < self.doc.nodes.items.len and blk: {
                const host = self.doc.get(host_id);
                break :blk self.limits.shadow_roots and host.kind == .element and
                    host.namespace == .html and
                    host.shadow_root == none and
                    isValidShadowHostTag(host.tag);
            };
            if (host_valid) {
                if (self.shadow_depth >= self.limits.max_shadow_depth) {
                    return error.MaxShadowDepthExceeded;
                }
                const sr_id = try self.createNode(.{
                    .kind = .shadow_root,
                    .shadow_host = host_id,
                    .shadow_mode = sr_mode,
                    .shadow_delegates_focus = hasAttrInSlice(attrs, "shadowrootdelegatesfocus"),
                    .shadow_clonable = hasAttrInSlice(attrs, "shadowrootclonable"),
                    .shadow_serializable = hasAttrInSlice(attrs, "shadowrootserializable"),
                });
                self.doc.getMut(host_id).shadow_root = sr_id;
                if (self.doc.changes) |changes| changes.note(.{ .shadow = .{ .host = host_id, .root = sr_id } });
                template_frag = sr_id;
                is_dsd = true;
                self.shadow_depth += 1;
            } else {
                template_frag = try self.createNode(.{ .kind = .document_fragment });
            }
        } else {
            template_frag = try self.createNode(.{ .kind = .document_fragment });
        }
    }
    const id = try self.createNode(.{
        .kind = .element,
        .namespace = .html,
        .tag = tag,
        .attrs = attrs,
        .self_closing = self_closing,
        .template_content = template_frag,
        .is_declarative_shadow = is_dsd,
    });
    self.insertNodeAt(loc, id);
    try self.pushStack(id);
    if (std.mem.eql(u8, tag, "select") or self.selects.items.len != 0) {
        try selectedcontent.inserted(self, id, tag);
    }
    return id;
}

pub fn insertHtmlVoidElement(self: *Builder, tag: []const u8, attrs: []tokenizer.Attribute, self_closing: bool) Error!NodeId {
    const loc = self.appropriateInsertionLocation(null);
    const id = try self.createNode(.{
        .kind = .element,
        .namespace = .html,
        .tag = tag,
        .attrs = attrs,
        .self_closing = self_closing,
    });
    self.insertNodeAt(loc, id);
    return id;
}

pub fn insertImplicitHtml(self: *Builder, tag_lit: []const u8) Error!NodeId {
    const dup = try self.arenaAlloc().dupe(u8, tag_lit);
    return try self.insertHtmlElement(dup, &.{}, false);
}

pub fn cloneAttrs(self: *Builder, attrs: []const tokenizer.Attribute) Error![]tokenizer.Attribute {
    if (attrs.len == 0) return &.{};
    const out = try self.arenaAlloc().alloc(tokenizer.Attribute, attrs.len);
    for (attrs, 0..) |a, i| {
        out[i] = .{
            .name = try self.arenaAlloc().dupe(u8, a.name),
            .value = try self.arenaAlloc().dupe(u8, a.value),
        };
    }
    return out;
}

pub fn mergeMissingAttrs(self: *Builder, target_id: NodeId, new_attrs: []const tokenizer.Attribute) Error!void {
    if (new_attrs.len == 0) return;
    const existing = self.doc.get(target_id).attrs;
    var extra_count: usize = 0;
    for (new_attrs) |na| {
        if (!self.doc.hasAttr(target_id, na.name)) extra_count += 1;
    }
    if (extra_count == 0) return;
    const merged = try self.arenaAlloc().alloc(tokenizer.Attribute, existing.len + extra_count);
    @memcpy(merged[0..existing.len], existing);
    var idx = existing.len;
    for (new_attrs) |na| {
        if (!self.doc.hasAttr(target_id, na.name)) {
            merged[idx] = na;
            idx += 1;
        }
    }
    self.doc.getMut(target_id).attrs = merged;
    if (self.doc.changes) |changes| changes.note(.{ .attributes = .{ .node = target_id, .added = merged[existing.len..] } });
}
