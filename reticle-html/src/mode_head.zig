const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const none = document.none;
const Error = document.Error;
const isWhitespaceOnly = elements.isWhitespaceOnly;
const StepResult = tree_builder.StepResult;
const Builder = tree_builder.Builder;

pub fn modeInitial(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    switch (tok) {
        .text => |data| {
            if (isWhitespaceOnly(data)) return .done;
            self.doc.mode = .quirks;
            self.mode = .before_html;
            return .reprocess;
        },
        .comment, .processing_instruction => {
            try self.insertMiscAt(.{ .parent = self.doc.root }, tok);
            return .done;
        },
        .doctype => |data| {
            self.doc.doctype = data;
            self.doc.mode = data.mode();
            const id = try self.createNode(.{ .kind = .doctype, .text = try data.payload(self.arenaAlloc()) });
            self.doc.appendChild(self.doc.root, id);
            self.mode = .before_html;
            return .done;
        },
        else => {
            self.doc.mode = .quirks;
            self.mode = .before_html;
            return .reprocess;
        },
    }
}

pub fn modeBeforeHtml(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    switch (tok) {
        .doctype => return .done,
        .comment, .processing_instruction => {
            try self.insertMiscAt(.{ .parent = self.doc.root }, tok);
            return .done;
        },
        .text => |data| {
            if (isWhitespaceOnly(data)) return .done;
        },
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) {
                const id = try self.createNode(.{
                    .kind = .element,
                    .namespace = .html,
                    .tag = st.name,
                    .attrs = st.attrs,
                    .self_closing = st.self_closing,
                });
                self.doc.appendChild(self.doc.root, id);
                self.doc.html_id = id;
                try self.pushStack(id);
                self.mode = .before_head;
                return .done;
            }
        },
        .end_tag => |name| {
            if (!std.mem.eql(u8, name, "head") and
                !std.mem.eql(u8, name, "body") and
                !std.mem.eql(u8, name, "html") and
                !std.mem.eql(u8, name, "br"))
            {
                return .done;
            }
        },
        .eof => {},
    }
    const html_tag = try self.arenaAlloc().dupe(u8, "html");
    const id = try self.createNode(.{ .kind = .element, .namespace = .html, .tag = html_tag });
    self.doc.appendChild(self.doc.root, id);
    self.doc.html_id = id;
    try self.pushStack(id);
    self.mode = .before_head;
    return .reprocess;
}

pub fn modeBeforeHead(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    switch (tok) {
        .text => |data| {
            if (isWhitespaceOnly(data)) return .done;
        },
        .comment, .processing_instruction => {
            try self.insertMiscAt(self.appropriateInsertionLocation(null), tok);
            return .done;
        },
        .doctype => return .done,
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) {
                try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
            if (std.mem.eql(u8, st.name, "head")) {
                const id = try self.insertHtmlElement(st.name, st.attrs, st.self_closing);
                self.doc.head_id = id;
                self.mode = .in_head;
                return .done;
            }
        },
        .end_tag => |name| {
            if (!std.mem.eql(u8, name, "head") and
                !std.mem.eql(u8, name, "body") and
                !std.mem.eql(u8, name, "html") and
                !std.mem.eql(u8, name, "br"))
            {
                return .done;
            }
        },
        .eof => {},
    }
    const id = try self.insertImplicitHtml("head");
    self.doc.head_id = id;
    self.mode = .in_head;
    return .reprocess;
}

pub fn modeInHead(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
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
            const tag = st.name;
            if (std.mem.eql(u8, tag, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
            if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                std.mem.eql(u8, tag, "meta"))
            {
                _ = try self.insertHtmlVoidElement(tag, st.attrs, st.self_closing);
                return .done;
            }
            if (std.mem.eql(u8, tag, "title")) {
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                if (lex) |l| l.setContentMode(.rcdata, tag);
                self.original_mode = self.mode;
                self.mode = .text;
                return .done;
            }
            if (std.mem.eql(u8, tag, "noframes") or std.mem.eql(u8, tag, "style") or
                (self.limits.scripting and std.mem.eql(u8, tag, "noscript")))
            {
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                if (lex) |l| l.setContentMode(.rawtext, tag);
                self.original_mode = self.mode;
                self.mode = .text;
                return .done;
            }
            if (std.mem.eql(u8, tag, "noscript")) {
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.mode = .in_head_noscript;
                return .done;
            }
            if (std.mem.eql(u8, tag, "script")) {
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                if (lex) |l| l.setContentMode(.script_data, tag);
                self.original_mode = self.mode;
                self.mode = .text;
                return .done;
            }
            if (std.mem.eql(u8, tag, "template")) {
                _ = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                try self.pushActiveFormattingMarker();
                self.frameset_ok = false;
                self.mode = .in_template;
                try self.template_modes.append(self.arenaAlloc(), .in_template);
                return .done;
            }
            if (std.mem.eql(u8, tag, "head")) return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "head")) {
                _ = self.popStack();
                self.mode = .after_head;
                return .done;
            }
            if (std.mem.eql(u8, name, "template")) {
                if (self.findOpenHtmlIndex("template") == null) return .done;
                self.generateImpliedEndTagsThoroughly();
                self.closeTemplateElement();
                self.clearActiveFormattingToLastMarker();
                if (self.template_modes.items.len > 0) _ = self.template_modes.pop();
                self.resetInsertionModeAppropriately();
                return .done;
            }
            if (!std.mem.eql(u8, name, "body") and !std.mem.eql(u8, name, "html") and !std.mem.eql(u8, name, "br")) {
                return .done;
            }
        },
        .eof => {},
    }
    _ = self.popStack();
    self.mode = .after_head;
    return .reprocess;
}

pub fn modeInHeadNoscript(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .doctype => return .done,
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
            if (std.mem.eql(u8, st.name, "basefont") or std.mem.eql(u8, st.name, "bgsound") or
                std.mem.eql(u8, st.name, "link") or std.mem.eql(u8, st.name, "meta") or
                std.mem.eql(u8, st.name, "noframes") or std.mem.eql(u8, st.name, "style"))
            {
                return try self.modeInHead(tok, lex);
            }
            if (std.mem.eql(u8, st.name, "head") or std.mem.eql(u8, st.name, "noscript")) return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "noscript")) {
                _ = self.popStack();
                self.mode = .in_head;
                return .done;
            }
            if (!std.mem.eql(u8, name, "br")) return .done;
        },
        .text => |data| {
            if (isWhitespaceOnly(data)) return try self.modeInHead(tok, lex);
        },
        .comment, .processing_instruction => return try self.modeInHead(tok, lex),
        .eof => {},
    }
    _ = self.popStack();
    self.mode = .in_head;
    return .reprocess;
}

pub fn modeAfterHead(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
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
            const tag = st.name;
            if (std.mem.eql(u8, tag, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
            if (std.mem.eql(u8, tag, "body")) {
                const id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.doc.body_id = id;
                self.frameset_ok = false;
                self.mode = .in_body;
                return .done;
            }
            if (std.mem.eql(u8, tag, "frameset")) {
                self.doc.body_id = try self.insertHtmlElement(tag, st.attrs, st.self_closing);
                self.mode = .in_frameset;
                return .done;
            }
            if (std.mem.eql(u8, tag, "base") or std.mem.eql(u8, tag, "basefont") or
                std.mem.eql(u8, tag, "bgsound") or std.mem.eql(u8, tag, "link") or
                std.mem.eql(u8, tag, "meta") or std.mem.eql(u8, tag, "noframes") or
                std.mem.eql(u8, tag, "script") or std.mem.eql(u8, tag, "style") or
                std.mem.eql(u8, tag, "template") or std.mem.eql(u8, tag, "title"))
            {
                if (self.doc.head_id != none) {
                    try self.pushStack(self.doc.head_id);
                    const res = try self.modeInHead(tok, lex);
                    if (self.stackIndexOf(self.doc.head_id)) |hidx| {
                        _ = self.stack.orderedRemove(hidx);
                    }
                    return res;
                }
            }
            if (std.mem.eql(u8, tag, "head")) return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "template")) {
                return try self.modeInHead(tok, lex);
            }
            if (!std.mem.eql(u8, name, "body") and !std.mem.eql(u8, name, "html") and !std.mem.eql(u8, name, "br")) {
                return .done;
            }
        },
        .eof => {},
    }
    const id = try self.insertImplicitHtml("body");
    self.doc.body_id = id;
    self.mode = .in_body;
    return .reprocess;
}

pub fn modeText(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    switch (tok) {
        .text => |data| {
            try self.insertTextAt(self.appropriateInsertionLocation(null), data);
            return .done;
        },
        .end_tag => {
            _ = self.popStack();
            self.mode = self.original_mode;
            return .done;
        },
        .eof => {
            _ = self.popStack();
            self.mode = self.original_mode;
            return .reprocess;
        },
        else => {
            _ = self.popStack();
            self.mode = self.original_mode;
            return .reprocess;
        },
    }
}
