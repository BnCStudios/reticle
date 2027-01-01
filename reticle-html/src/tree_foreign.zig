const std = @import("std");
const foreign = @import("foreign.zig");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const Namespace = foreign.Namespace;
const NodeId = document.NodeId;
const none = document.none;
const Error = document.Error;
const isWhitespaceOnly = elements.isWhitespaceOnly;
const StepResult = tree_builder.StepResult;
const Builder = tree_builder.Builder;

pub fn adjustedCurrentNode(self: *Builder) ?NodeId {
    if (self.stack.items.len == 0) return null;
    if (self.fragment_context != none and self.stack.items.len == 1) {
        return self.fragment_context;
    }
    return self.stack.items[self.stack.items.len - 1];
}

pub fn shouldUseForeignContentRules(self: *Builder, tok: tokenizer.Token) bool {
    const cur_id = self.adjustedCurrentNode() orelse return false;
    const cur = self.doc.get(cur_id);
    if (cur.kind != .element or cur.namespace == .html) return false;
    if (tok == .eof) return false;

    if (cur.namespace == .mathml and foreign.isMathMlTextIntegrationPoint(.mathml, cur.tag)) {
        switch (tok) {
            .start_tag => |st| {
                if (!std.mem.eql(u8, st.name, "mglyph") and !std.mem.eql(u8, st.name, "malignmark")) {
                    return false;
                }
            },
            .text => return false,
            else => {},
        }
    }

    if (cur.namespace == .mathml and std.mem.eql(u8, cur.tag, "annotation-xml")) {
        if (tok == .start_tag and std.mem.eql(u8, tok.start_tag.name, "svg")) {
            return false;
        }
    }

    const encoding = if (cur.namespace == .mathml) self.doc.getAttr(cur_id, "encoding") else null;
    if (foreign.isHtmlIntegrationPoint(cur.namespace, cur.tag, encoding)) {
        switch (tok) {
            .start_tag, .text => return false,
            else => {},
        }
    }

    return true;
}

pub fn insertForeignElement(self: *Builder, ns: Namespace, st: tokenizer.StartTag) Error!void {
    // Token strings live in the document arena. Adjusted names are static.
    // Keep qualified names for serialization and allocate the parallel URI
    // slice only when the first namespaced attribute appears.
    var uris: ?[][]const u8 = null;
    for (st.attrs, 0..) |*attr, i| {
        attr.name = if (ns == .svg)
            foreign.adjustSvgAttrName(attr.name)
        else
            foreign.adjustMathMlAttrName(attr.name);
        const uri = foreign.attributeNamespace(attr.name);
        if (uri.len == 0) continue;
        if (uris == null) {
            uris = try self.arenaAlloc().alloc([]const u8, st.attrs.len);
            @memset(uris.?, "");
        }
        uris.?[i] = uri;
    }
    const id = try self.createNode(.{
        .kind = .element,
        .namespace = ns,
        .tag = if (ns == .svg) foreign.adjustSvgTagName(st.name) else st.name,
        .attrs = st.attrs,
        .self_closing = st.self_closing,
    });
    if (uris) |attributes| {
        try self.doc.namespaces.put(self.arenaAlloc(), id, .{
            .element = foreign.namespaceUri(ns),
            .attributes = attributes,
        });
    }
    self.insertNodeAt(self.appropriateInsertionLocation(null), id);
    if (!st.self_closing) try self.pushStack(id);
}

fn popToHtmlIntegrationPoint(self: *Builder) void {
    while (self.stack.items.len > 0) {
        const id = self.current();
        const node = self.doc.get(id);
        if (node.namespace == .html) return;
        const encoding = if (node.namespace == .mathml) self.doc.getAttr(id, "encoding") else null;
        if (foreign.isHtmlIntegrationPoint(node.namespace, node.tag, encoding) or
            foreign.isMathMlTextIntegrationPoint(node.namespace, node.tag)) return;
        _ = self.stack.pop();
    }
}

pub fn processForeignToken(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text => |data| {
            if (std.mem.indexOfScalar(u8, data, 0) != null) {
                // A replacement for a NUL does not clear the frameset-ok flag.
                if (!isWhitespaceOnly(try self.withoutNulls(data))) self.frameset_ok = false;
                const text = try std.mem.replaceOwned(u8, self.arenaAlloc(), data, "\x00", "\u{fffd}");
                try self.insertTextAt(self.appropriateInsertionLocation(null), text);
            } else {
                if (!isWhitespaceOnly(data)) self.frameset_ok = false;
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
            }
            return .done;
        },
        .comment, .processing_instruction => {
            try self.insertMiscAt(self.appropriateInsertionLocation(null), tok);
            return .done;
        },
        .doctype => return .done,
        .start_tag => |st| {
            var is_breakout = foreign.isHtmlBreakoutTag(st.name);
            if (!is_breakout and std.mem.eql(u8, st.name, "font")) {
                for (st.attrs) |a| {
                    if (std.mem.eql(u8, a.name, "color") or
                        std.mem.eql(u8, a.name, "face") or
                        std.mem.eql(u8, a.name, "size"))
                    {
                        is_breakout = true;
                        break;
                    }
                }
            }
            if (is_breakout) {
                popToHtmlIntegrationPoint(self);
                // Dispatch directly. At a fragment root the adjusted current
                // node still comes from the foreign context element.
                return try self.processInMode(self.mode, tok, lex);
            }

            const cur_ns = self.doc.get(self.adjustedCurrentNode() orelse self.current()).namespace;
            try insertForeignElement(self, cur_ns, st);
            return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "br") or std.mem.eql(u8, name, "p")) {
                popToHtmlIntegrationPoint(self);
                return try self.processInMode(self.mode, tok, lex);
            }
            if (self.stack.items.len <= 1) return .done;
            const top = self.doc.get(self.current());
            if (top.namespace == .svg and std.mem.eql(u8, top.tag, "script") and std.mem.eql(u8, name, "script")) {
                _ = self.stack.pop();
                return .done;
            }
            var idx = self.stack.items.len;
            while (idx > 0) {
                idx -= 1;
                const node = self.doc.get(self.stack.items[idx]);
                if (node.namespace == .html) {
                    return try self.processInMode(self.mode, tok, lex);
                }
                if (std.ascii.eqlIgnoreCase(node.tag, name)) {
                    self.stack.items.len = idx;
                    return .done;
                }
            }
            return .done;
        },
        .eof => return .done,
    }
}

test {
    _ = @import("foreign_tests.zig");
}
