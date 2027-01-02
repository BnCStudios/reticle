const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const Error = document.Error;
const isTableSection = elements.isTableSection;
const InsertionMode = tree_builder.InsertionMode;
const StepResult = tree_builder.StepResult;
const Builder = tree_builder.Builder;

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
