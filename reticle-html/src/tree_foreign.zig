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

pub fn adjustForeignAttrs(self: *Builder, ns: Namespace, attrs: []tokenizer.Attribute) Error![]tokenizer.Attribute {
    if (attrs.len == 0) return attrs;
    const out = try self.arenaAlloc().alloc(tokenizer.Attribute, attrs.len);
    for (attrs, 0..) |a, i| {
        var name = a.name;
        if (ns == .svg) {
            name = foreign.adjustSvgAttrName(name);
        } else if (ns == .mathml) {
            name = foreign.adjustMathMlAttrName(name);
        }
        out[i] = .{
            .name = try self.arenaAlloc().dupe(u8, name),
            .value = a.value,
        };
    }
    return out;
}

pub fn processForeignToken(self: *Builder, tok: tokenizer.Token) Error!StepResult {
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
            if (is_breakout and !(self.fragment_context != none and self.stack.items.len == 1)) {
                while (self.stack.items.len > 0) {
                    const top_id = self.current();
                    const top = self.doc.get(top_id);
                    if (top.namespace == .html) break;
                    const enc = if (top.namespace == .mathml) self.doc.getAttr(top_id, "encoding") else null;
                    if (foreign.isHtmlIntegrationPoint(top.namespace, top.tag, enc)) break;
                    if (top.namespace == .mathml and foreign.isMathMlTextIntegrationPoint(.mathml, top.tag)) break;
                    _ = self.stack.pop();
                }
                return .reprocess;
            }

            const cur_ns = self.doc.get(self.adjustedCurrentNode() orelse self.current()).namespace;
            const adj_name = if (cur_ns == .svg) foreign.adjustSvgTagName(st.name) else st.name;
            const owned_name = try self.arenaAlloc().dupe(u8, adj_name);
            const adj_attrs = try self.adjustForeignAttrs(cur_ns, st.attrs);
            const loc = self.appropriateInsertionLocation(null);
            const id = try self.createNode(.{
                .kind = .element,
                .namespace = cur_ns,
                .tag = owned_name,
                .attrs = adj_attrs,
                .self_closing = st.self_closing,
            });
            self.insertNodeAt(loc, id);
            if (!st.self_closing) {
                try self.pushStack(id);
            }
            return .done;
        },
        .end_tag => |name| {
            if (self.stack.items.len == 0) return .done;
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
                    return try self.processInMode(self.mode, tok, null);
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
