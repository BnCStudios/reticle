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

pub fn modeAfterBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text => |data| {
            if (isWhitespaceOnly(data)) return try self.modeInBody(tok, lex);
        },
        .comment, .processing_instruction => {
            const target = if (self.doc.html_id != none) self.doc.html_id else if (self.stack.items.len > 0) self.stack.items[0] else self.doc.root;
            try self.insertMiscAt(.{ .parent = target }, tok);
            return .done;
        },
        .doctype => return .done,
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "html")) {
                if (self.fragment_context == none) self.mode = .after_after_body;
                return .done;
            }
        },
        .eof => return .done,
    }
    self.mode = .in_body;
    return .reprocess;
}

// Character tokens arrive in runs. Ignore only the non-space characters,
// collecting the rest before insertion to avoid repeatedly merging text nodes.
fn framesetWhitespace(self: *Builder, data: []const u8) Error![]const u8 {
    if (isWhitespaceOnly(data)) return data;
    var spaces: std.ArrayListUnmanaged(u8) = .empty;
    for (data) |c| switch (c) {
        ' ', '\t', '\n', '\r', '\x0c' => try spaces.append(self.arenaAlloc(), c),
        else => {},
    };
    return spaces.items;
}

fn framesetContent(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .text => |data| {
            const spaces = try framesetWhitespace(self, data);
            if (spaces.len == 0) return .done;
            if (self.mode == .after_after_frameset) return try self.modeInBody(.{ .text = spaces }, lex);
            try self.insertTextAt(self.appropriateInsertionLocation(null), spaces);
        },
        .comment, .processing_instruction => {
            const loc = if (self.mode == .after_after_frameset)
                self.appropriateInsertionLocation(self.doc.root)
            else
                self.appropriateInsertionLocation(null);
            try self.insertMiscAt(loc, tok);
        },
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) return try self.modeInBody(tok, lex);
            if (std.mem.eql(u8, st.name, "noframes")) return try self.modeInHead(tok, lex);
        },
        else => {},
    }
    return .done;
}

pub fn modeInFrameset(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "frameset")) {
                _ = try self.insertHtmlElement(st.name, st.attrs, st.self_closing);
                return .done;
            }
            if (std.mem.eql(u8, st.name, "frame")) {
                _ = try self.insertHtmlVoidElement(st.name, st.attrs, st.self_closing);
                return .done;
            }
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "frameset")) {
                if (self.currentIsHtml("html")) return .done;
                _ = self.popStack();
                if (self.fragment_context == none and !self.currentIsHtml("frameset")) self.mode = .after_frameset;
            }
            return .done;
        },
        else => {},
    }
    return try framesetContent(self, tok, lex);
}

pub fn modeAfterFrameset(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    if (tok == .end_tag and std.mem.eql(u8, tok.end_tag, "html")) {
        self.mode = .after_after_frameset;
        return .done;
    }
    return try framesetContent(self, tok, lex);
}

pub fn modeAfterAfterBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .comment, .processing_instruction => {
            try self.insertMiscAt(.{ .parent = self.doc.root }, tok);
            return .done;
        },
        .doctype => return .done,
        .text => |data| {
            if (isWhitespaceOnly(data)) return try self.modeInBody(tok, lex);
        },
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
        },
        .eof => return .done,
        else => {},
    }
    self.mode = .in_body;
    return .reprocess;
}

pub fn modeAfterAfterFrameset(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    return try framesetContent(self, tok, lex);
}
