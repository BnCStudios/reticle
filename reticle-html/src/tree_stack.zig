const std = @import("std");
const foreign = @import("foreign.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const NodeId = document.NodeId;
const Error = document.Error;
const Node = document.Node;
const isHeadingTag = elements.isHeadingTag;
const isTableSection = elements.isTableSection;
const isImpliedEndTag = elements.isImpliedEndTag;
const isImpliedEndTagThorough = elements.isImpliedEndTagThorough;
const Builder = tree_builder.Builder;

const ScopeKind = enum {
    default,
    list_item,
    button,
    table,
    select,
};

pub fn pushStack(self: *Builder, id: NodeId) Error!void {
    if (self.stack.items.len >= self.limits.max_depth) return error.MaxDepthExceeded;
    try self.stack.append(self.arenaAlloc(), id);
}

pub fn popStack(self: *Builder) ?NodeId {
    if (self.stack.items.len == 0) return null;
    return self.stack.pop();
}

pub fn currentIsHtml(self: *Builder, tag: []const u8) bool {
    return self.doc.isElementInNs(self.current(), .html, tag);
}

pub fn findOpenHtmlIndex(self: *Builder, tag: []const u8) ?usize {
    var i = self.stack.items.len;
    while (i > 0) {
        i -= 1;
        if (self.doc.isElementInNs(self.stack.items[i], .html, tag)) return i;
    }
    return null;
}

pub fn stackIndexOf(self: *Builder, id: NodeId) ?usize {
    var i = self.stack.items.len;
    while (i > 0) {
        i -= 1;
        if (self.stack.items[i] == id) return i;
    }
    return null;
}

fn isScopeBoundary(node: *const Node, kind: ScopeKind) bool {
    if (node.kind != .element) return false;
    switch (kind) {
        .table => {
            return node.namespace == .html and (std.mem.eql(u8, node.tag, "html") or
                std.mem.eql(u8, node.tag, "table") or
                std.mem.eql(u8, node.tag, "template"));
        },
        .select => {
            if (node.namespace != .html) return true;
            return !std.mem.eql(u8, node.tag, "optgroup") and !std.mem.eql(u8, node.tag, "option");
        },
        .default, .list_item, .button => {
            switch (node.namespace) {
                .html => {
                    if (std.mem.eql(u8, node.tag, "applet") or
                        std.mem.eql(u8, node.tag, "caption") or
                        std.mem.eql(u8, node.tag, "html") or
                        std.mem.eql(u8, node.tag, "table") or
                        std.mem.eql(u8, node.tag, "td") or
                        std.mem.eql(u8, node.tag, "th") or
                        std.mem.eql(u8, node.tag, "marquee") or
                        std.mem.eql(u8, node.tag, "object") or
                        std.mem.eql(u8, node.tag, "template"))
                    {
                        return true;
                    }
                    if (kind == .list_item and (std.mem.eql(u8, node.tag, "ol") or std.mem.eql(u8, node.tag, "ul"))) {
                        return true;
                    }
                    if (kind == .button and std.mem.eql(u8, node.tag, "button")) {
                        return true;
                    }
                    return false;
                },
                .other => return false,
                .mathml => return foreign.isMathMlTextIntegrationPoint(.mathml, node.tag) or std.mem.eql(u8, node.tag, "annotation-xml"),
                .svg => return std.mem.eql(u8, node.tag, "foreignObject") or
                    std.mem.eql(u8, node.tag, "desc") or
                    std.mem.eql(u8, node.tag, "title"),
            }
        },
    }
}

pub fn hasInScope(self: *Builder, tag: []const u8, kind: ScopeKind) bool {
    var i = self.stack.items.len;
    while (i > 0) {
        i -= 1;
        const node = self.doc.get(self.stack.items[i]);
        if (node.kind == .element and node.namespace == .html and std.mem.eql(u8, node.tag, tag)) {
            return true;
        }
        if (isScopeBoundary(node, kind)) return false;
    }
    return false;
}

pub fn hasNodeInDefaultScope(self: *Builder, target_id: NodeId) bool {
    var i = self.stack.items.len;
    while (i > 0) {
        i -= 1;
        const id = self.stack.items[i];
        if (id == target_id) return true;
        if (isScopeBoundary(self.doc.get(id), .default)) return false;
    }
    return false;
}

pub fn hasHeadingInScope(self: *Builder) bool {
    var i = self.stack.items.len;
    while (i > 0) {
        i -= 1;
        const node = self.doc.get(self.stack.items[i]);
        if (node.kind == .element and node.namespace == .html and isHeadingTag(node.tag)) {
            return true;
        }
        if (isScopeBoundary(node, .default)) return false;
    }
    return false;
}

pub fn popUntilHtml(self: *Builder, tag: []const u8) void {
    while (self.stack.items.len > 0) {
        const popped = self.stack.pop().?;
        if (self.doc.isElementInNs(popped, .html, tag)) return;
    }
}

pub fn generateImpliedEndTags(self: *Builder, except: ?[]const u8) void {
    while (self.stack.items.len > 0) {
        const node = self.doc.get(self.current());
        if (node.kind == .element and node.namespace == .html and isImpliedEndTag(node.tag)) {
            if (except) |ex| {
                if (std.mem.eql(u8, node.tag, ex)) return;
            }
            _ = self.stack.pop();
        } else {
            return;
        }
    }
}

pub fn generateImpliedEndTagsThoroughly(self: *Builder) void {
    while (self.stack.items.len > 0) {
        const node = self.doc.get(self.current());
        if (node.kind == .element and node.namespace == .html and isImpliedEndTagThorough(node.tag)) {
            _ = self.stack.pop();
        } else {
            return;
        }
    }
}

pub fn closePElement(self: *Builder) void {
    self.generateImpliedEndTags("p");
    self.popUntilHtml("p");
}

pub fn clearStackBackToTableContext(self: *Builder) void {
    while (self.stack.items.len > 0) {
        const node = self.doc.get(self.current());
        if (node.kind == .element and node.namespace == .html and
            (std.mem.eql(u8, node.tag, "table") or
                std.mem.eql(u8, node.tag, "template") or
                std.mem.eql(u8, node.tag, "html")))
        {
            return;
        }
        _ = self.stack.pop();
    }
}

pub fn clearStackBackToTableBodyContext(self: *Builder) void {
    while (self.stack.items.len > 0) {
        const node = self.doc.get(self.current());
        if (node.kind == .element and node.namespace == .html and
            (isTableSection(node.tag) or
                std.mem.eql(u8, node.tag, "template") or
                std.mem.eql(u8, node.tag, "html")))
        {
            return;
        }
        _ = self.stack.pop();
    }
}

pub fn clearStackBackToTableRowContext(self: *Builder) void {
    while (self.stack.items.len > 0) {
        const node = self.doc.get(self.current());
        if (node.kind == .element and node.namespace == .html and
            (std.mem.eql(u8, node.tag, "tr") or
                std.mem.eql(u8, node.tag, "template") or
                std.mem.eql(u8, node.tag, "html")))
        {
            return;
        }
        _ = self.stack.pop();
    }
}
