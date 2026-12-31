const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const none = document.none;
const Error = document.Error;
const isTableSection = elements.isTableSection;
const InsertionMode = tree_builder.InsertionMode;
const StepResult = tree_builder.StepResult;
const Builder = tree_builder.Builder;

pub fn modeInSelect(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text => |data| {
            try self.insertTextAt(self.appropriateInsertionLocation(null), try self.withoutNulls(data));
            return .done;
        },
        .comment, .processing_instruction => {
            try self.insertMiscAt(self.appropriateInsertionLocation(null), tok);
            return .done;
        },
        .doctype => return .done,
        .start_tag => |st| {
            const tag = st.name;
            if (std.mem.eql(u8, tag, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
            if (std.mem.eql(u8, tag, "option")) {
                if (self.currentIsHtml("option")) _ = self.popStack();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }
            if (std.mem.eql(u8, tag, "optgroup")) {
                if (self.currentIsHtml("option")) _ = self.popStack();
                if (self.currentIsHtml("optgroup")) _ = self.popStack();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                return .done;
            }
            if (std.mem.eql(u8, tag, "hr")) {
                if (self.currentIsHtml("option")) _ = self.popStack();
                if (self.currentIsHtml("optgroup")) _ = self.popStack();
                _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                return .done;
            }
            if (std.mem.eql(u8, tag, "select")) {
                if (!self.hasInScope("select", .select)) return .done;
                self.popUntilHtml("select");
                self.resetInsertionModeAppropriately();
                return .done;
            }
            if (std.mem.eql(u8, tag, "input") or std.mem.eql(u8, tag, "keygen") or std.mem.eql(u8, tag, "textarea")) {
                if (!self.hasInScope("select", .select)) return .done;
                self.popUntilHtml("select");
                self.resetInsertionModeAppropriately();
                return .reprocess;
            }
            if (std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "template")) {
                return try self.modeInHead(tok, lex);
            }
            return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "optgroup")) {
                if (self.currentIsHtml("option") and self.stack.items.len >= 2 and
                    self.doc.isElementInNs(self.stack.items[self.stack.items.len - 2], .html, "optgroup"))
                {
                    _ = self.popStack();
                }
                if (self.currentIsHtml("optgroup")) _ = self.popStack();
                return .done;
            }
            if (std.mem.eql(u8, name, "option")) {
                if (self.currentIsHtml("option")) _ = self.popStack();
                return .done;
            }
            if (std.mem.eql(u8, name, "select")) {
                if (!self.hasInScope("select", .select)) return .done;
                self.popUntilHtml("select");
                self.resetInsertionModeAppropriately();
                return .done;
            }
            if (std.mem.eql(u8, name, "template")) {
                return try self.modeInHead(tok, lex);
            }
            return .done;
        },
        .eof => return try self.modeInBody(tok, lex),
    }
}

pub fn modeInSelectInTable(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "caption") or std.mem.eql(u8, st.name, "table") or
                isTableSection(st.name) or std.mem.eql(u8, st.name, "tr") or
                std.mem.eql(u8, st.name, "td") or std.mem.eql(u8, st.name, "th"))
            {
                self.popUntilHtml("select");
                self.resetInsertionModeAppropriately();
                return .reprocess;
            }
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "caption") or std.mem.eql(u8, name, "table") or
                isTableSection(name) or std.mem.eql(u8, name, "tr") or
                std.mem.eql(u8, name, "td") or std.mem.eql(u8, name, "th"))
            {
                if (!self.hasInScope(name, .table)) return .done;
                self.popUntilHtml("select");
                self.resetInsertionModeAppropriately();
                return .reprocess;
            }
        },
        else => {},
    }
    return try self.modeInSelect(tok, lex);
}

pub fn modeInTemplate(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text, .comment, .processing_instruction, .doctype => return try self.modeInBody(tok, lex),
        .start_tag => |st| {
            const tag = st.name;
            if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                std.mem.eql(u8, tag, "meta") or std.mem.eql(u8, tag, "noframes") or
                std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "style") or
                std.mem.eql(u8, tag, "template") or std.mem.eql(u8, tag, "title"))
            {
                return try self.modeInHead(tok, lex);
            }
            const next_mode: InsertionMode = if (std.mem.eql(u8, tag, "caption") or
                std.mem.eql(u8, tag, "colgroup") or isTableSection(tag))
                .in_table
            else if (std.mem.eql(u8, tag, "col"))
                .in_column_group
            else if (std.mem.eql(u8, tag, "tr"))
                .in_table_body
            else if (std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th"))
                .in_row
            else
                .in_body;

            if (self.template_modes.items.len > 0) _ = self.template_modes.pop();
            try self.template_modes.append(self.arenaAlloc(), next_mode);
            self.mode = next_mode;
            return .reprocess;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "template")) {
                return try self.modeInHead(tok, lex);
            }
            return .done;
        },
        .eof => {
            if (self.findOpenHtmlIndex("template") == null) return .done;
            self.closeTemplateElement();
            self.clearActiveFormattingToLastMarker();
            if (self.template_modes.items.len > 0) _ = self.template_modes.pop();
            self.resetInsertionModeAppropriately();
            return .reprocess;
        },
    }
}
