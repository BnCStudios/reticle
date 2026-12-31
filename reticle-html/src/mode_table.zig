const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const none = document.none;
const Error = document.Error;
const isTableSection = elements.isTableSection;
const isWhitespaceOnly = elements.isWhitespaceOnly;
const StepResult = tree_builder.StepResult;
const Builder = tree_builder.Builder;

pub fn modeInTable(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text => {
            const cur = self.doc.get(self.current());
            if (cur.namespace == .html and
                (std.mem.eql(u8, cur.tag, "table") or isTableSection(cur.tag) or std.mem.eql(u8, cur.tag, "tr")))
            {
                self.pending_table_chars.items.len = 0;
                self.pending_table_has_non_ws = false;
                self.original_mode = self.mode;
                self.mode = .in_table_text;
                return .reprocess;
            }
        },
        .comment, .processing_instruction => {
            try self.insertMiscAt(self.appropriateInsertionLocation(null), tok);
            return .done;
        },
        .doctype => return .done,
        .start_tag => |st| {
            const tag = st.name;
            if (std.mem.eql(u8, tag, "caption")) {
                self.clearStackBackToTableContext();
                try self.pushActiveFormattingMarker();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.mode = .in_caption;
                return .done;
            }
            if (std.mem.eql(u8, tag, "colgroup")) {
                self.clearStackBackToTableContext();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.mode = .in_column_group;
                return .done;
            }
            if (std.mem.eql(u8, tag, "col")) {
                self.clearStackBackToTableContext();
                _ = try self.insertImplicitHtml("colgroup");
                self.mode = .in_column_group;
                return .reprocess;
            }
            if (isTableSection(tag)) {
                self.clearStackBackToTableContext();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.mode = .in_table_body;
                return .done;
            }
            if (std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or std.mem.eql(u8, tag, "tr")) {
                self.clearStackBackToTableContext();
                _ = try self.insertImplicitHtml("tbody");
                self.mode = .in_table_body;
                return .reprocess;
            }
            if (std.mem.eql(u8, tag, "table")) {
                if (!self.hasInScope("table", .table)) return .done;
                self.popUntilHtml("table");
                self.resetInsertionModeAppropriately();
                return .reprocess;
            }
            if (std.mem.eql(u8, tag, "style") or std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "template")) {
                return try self.modeInHead(tok, lex);
            }
            if (std.mem.eql(u8, tag, "input")) {
                var is_hidden = false;
                for (st.attrs) |a| {
                    if (std.mem.eql(u8, a.name, "type") and std.ascii.eqlIgnoreCase(a.value, "hidden")) {
                        is_hidden = true;
                        break;
                    }
                }
                if (is_hidden) {
                    _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                    return .done;
                }
            }
            if (std.mem.eql(u8, tag, "form")) {
                if (self.findOpenHtmlIndex("template") != null or self.form_id != none) return .done;
                const id = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                self.form_id = id;
                return .done;
            }
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "table")) {
                if (!self.hasInScope("table", .table)) return .done;
                self.popUntilHtml("table");
                self.resetInsertionModeAppropriately();
                return .done;
            }
            if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                std.mem.eql(u8, name, "html") or isTableSection(name) or
                std.mem.eql(u8, name, "td") or std.mem.eql(u8, name, "th") or
                std.mem.eql(u8, name, "tr"))
            {
                return .done;
            }
            if (std.mem.eql(u8, name, "template")) {
                return try self.modeInHead(tok, lex);
            }
        },
        .eof => return try self.modeInBody(tok, lex),
    }

    const prev_foster = self.foster_parenting;
    self.foster_parenting = true;
    defer self.foster_parenting = prev_foster;
    return try self.modeInBody(tok, lex);
}

pub fn modeInTableText(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    if (tok == .text) {
        const data = try self.withoutNulls(tok.text);
        if (!isWhitespaceOnly(data)) self.pending_table_has_non_ws = true;
        try self.pending_table_chars.appendSlice(self.arenaAlloc(), data);
        return .done;
    }

    if (self.pending_table_chars.items.len > 0) {
        const chars = try self.arenaAlloc().dupe(u8, self.pending_table_chars.items);
        self.pending_table_chars.items.len = 0;
        const has_non_ws = self.pending_table_has_non_ws;
        self.pending_table_has_non_ws = false;

        if (has_non_ws) {
            const prev_foster = self.foster_parenting;
            self.foster_parenting = true;
            defer self.foster_parenting = prev_foster;
            try self.reconstructActiveFormattingElements();
            try self.insertTextAt(self.appropriateInsertionLocation(null), chars);
            self.frameset_ok = false;
        } else {
            try self.insertTextAt(self.appropriateInsertionLocation(null), chars);
        }
    }
    self.mode = self.original_mode;
    return .reprocess;
}

pub fn modeInCaption(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "caption")) {
                if (!self.hasInScope("caption", .table)) return .done;
                self.generateImpliedEndTags(null);
                self.popUntilHtml("caption");
                self.clearActiveFormattingToLastMarker();
                self.mode = .in_table;
                return .done;
            }
            if (std.mem.eql(u8, name, "table")) {
                if (!self.hasInScope("caption", .table)) return .done;
                self.generateImpliedEndTags(null);
                self.popUntilHtml("caption");
                self.clearActiveFormattingToLastMarker();
                self.mode = .in_table;
                return .reprocess;
            }
            if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "col") or
                std.mem.eql(u8, name, "colgroup") or std.mem.eql(u8, name, "html") or
                isTableSection(name) or std.mem.eql(u8, name, "td") or
                std.mem.eql(u8, name, "th") or std.mem.eql(u8, name, "tr"))
            {
                return .done;
            }
        },
        .start_tag => |st| {
            const tag = st.name;
            if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                std.mem.eql(u8, tag, "colgroup") or isTableSection(tag) or
                std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or
                std.mem.eql(u8, tag, "tr"))
            {
                if (!self.hasInScope("caption", .table)) return .done;
                self.generateImpliedEndTags(null);
                self.popUntilHtml("caption");
                self.clearActiveFormattingToLastMarker();
                self.mode = .in_table;
                return .reprocess;
            }
        },
        else => {},
    }
    return try self.modeInBody(tok, lex);
}

pub fn modeInColumnGroup(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text => |data| {
            if (isWhitespaceOnly(data)) {
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
                return .done;
            }
        },
        .comment, .processing_instruction => {
            try self.insertMiscAt(self.appropriateInsertionLocation(null), tok);
            return .done;
        },
        .doctype => return .done,
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
            if (std.mem.eql(u8, st.name, "col")) {
                _ = try self.insertHtmlVoidElement(st.name, st.attrs, st.self_closing);
                return .done;
            }
            if (std.mem.eql(u8, st.name, "template")) {
                return try self.modeInHead(tok, lex);
            }
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "colgroup")) {
                if (!self.currentIsHtml("colgroup")) return .done;
                _ = self.popStack();
                self.mode = .in_table;
                return .done;
            }
            if (std.mem.eql(u8, name, "col")) return .done;
            if (std.mem.eql(u8, name, "template")) {
                return try self.modeInHead(tok, lex);
            }
        },
        .eof => return try self.modeInBody(tok, lex),
    }
    if (!self.currentIsHtml("colgroup")) return .done;
    _ = self.popStack();
    self.mode = .in_table;
    return .reprocess;
}

pub fn modeInTableBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .start_tag => |st| {
            const tag = st.name;
            if (std.mem.eql(u8, tag, "tr")) {
                self.clearStackBackToTableBodyContext();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.mode = .in_row;
                return .done;
            }
            if (std.mem.eql(u8, tag, "th") or std.mem.eql(u8, tag, "td")) {
                self.clearStackBackToTableBodyContext();
                _ = try self.insertImplicitHtml("tr");
                self.mode = .in_row;
                return .reprocess;
            }
            if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                std.mem.eql(u8, tag, "colgroup") or isTableSection(tag))
            {
                if (!self.hasInScope("tbody", .table) and
                    !self.hasInScope("thead", .table) and
                    !self.hasInScope("tfoot", .table))
                {
                    return .done;
                }
                self.clearStackBackToTableBodyContext();
                _ = self.popStack();
                self.mode = .in_table;
                return .reprocess;
            }
        },
        .end_tag => |name| {
            if (isTableSection(name)) {
                if (!self.hasInScope(name, .table)) return .done;
                self.clearStackBackToTableBodyContext();
                _ = self.popStack();
                self.mode = .in_table;
                return .done;
            }
            if (std.mem.eql(u8, name, "table")) {
                if (!self.hasInScope("tbody", .table) and
                    !self.hasInScope("thead", .table) and
                    !self.hasInScope("tfoot", .table))
                {
                    return .done;
                }
                self.clearStackBackToTableBodyContext();
                _ = self.popStack();
                self.mode = .in_table;
                return .reprocess;
            }
            if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                std.mem.eql(u8, name, "html") or std.mem.eql(u8, name, "td") or
                std.mem.eql(u8, name, "th") or std.mem.eql(u8, name, "tr"))
            {
                return .done;
            }
        },
        else => {},
    }
    return try self.modeInTable(tok, lex);
}

pub fn modeInRow(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .start_tag => |st| {
            const tag = st.name;
            if (std.mem.eql(u8, tag, "th") or std.mem.eql(u8, tag, "td")) {
                self.clearStackBackToTableRowContext();
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.mode = .in_cell;
                try self.pushActiveFormattingMarker();
                return .done;
            }
            if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                std.mem.eql(u8, tag, "colgroup") or isTableSection(tag) or std.mem.eql(u8, tag, "tr"))
            {
                if (!self.hasInScope("tr", .table)) return .done;
                self.clearStackBackToTableRowContext();
                _ = self.popStack();
                self.mode = .in_table_body;
                return .reprocess;
            }
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "tr")) {
                if (!self.hasInScope("tr", .table)) return .done;
                self.clearStackBackToTableRowContext();
                _ = self.popStack();
                self.mode = .in_table_body;
                return .done;
            }
            if (std.mem.eql(u8, name, "table")) {
                if (!self.hasInScope("tr", .table)) return .done;
                self.clearStackBackToTableRowContext();
                _ = self.popStack();
                self.mode = .in_table_body;
                return .reprocess;
            }
            if (isTableSection(name)) {
                if (!self.hasInScope(name, .table) or !self.hasInScope("tr", .table)) return .done;
                self.clearStackBackToTableRowContext();
                _ = self.popStack();
                self.mode = .in_table_body;
                return .reprocess;
            }
            if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                std.mem.eql(u8, name, "html") or std.mem.eql(u8, name, "td") or
                std.mem.eql(u8, name, "th"))
            {
                return .done;
            }
        },
        else => {},
    }
    return try self.modeInTable(tok, lex);
}

pub fn closeCell(self: *Builder) void {
    self.generateImpliedEndTags(null);
    while (self.stack.items.len > 0) {
        const popped = self.stack.pop().?;
        const pn = self.doc.get(popped);
        if (pn.namespace == .html and (std.mem.eql(u8, pn.tag, "td") or std.mem.eql(u8, pn.tag, "th"))) {
            break;
        }
    }
    self.clearActiveFormattingToLastMarker();
    self.mode = .in_row;
}

pub fn modeInCell(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "td") or std.mem.eql(u8, name, "th")) {
                if (!self.hasInScope(name, .table)) return .done;
                self.generateImpliedEndTags(null);
                self.popUntilHtml(name);
                self.clearActiveFormattingToLastMarker();
                self.mode = .in_row;
                return .done;
            }
            if (std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "caption") or
                std.mem.eql(u8, name, "col") or std.mem.eql(u8, name, "colgroup") or
                std.mem.eql(u8, name, "html"))
            {
                return .done;
            }
            if (std.mem.eql(u8, name, "table") or isTableSection(name) or std.mem.eql(u8, name, "tr")) {
                if (!self.hasInScope(name, .table)) return .done;
                self.closeCell();
                return .reprocess;
            }
        },
        .start_tag => |st| {
            const tag = st.name;
            if (std.mem.eql(u8, tag, "caption") or std.mem.eql(u8, tag, "col") or
                std.mem.eql(u8, tag, "colgroup") or isTableSection(tag) or
                std.mem.eql(u8, tag, "td") or std.mem.eql(u8, tag, "th") or
                std.mem.eql(u8, tag, "tr"))
            {
                if (!self.hasInScope("td", .table) and !self.hasInScope("th", .table)) return .done;
                self.closeCell();
                return .reprocess;
            }
        },
        else => {},
    }
    return try self.modeInBody(tok, lex);
}
