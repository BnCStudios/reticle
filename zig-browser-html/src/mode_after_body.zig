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
        .comment => |data| {
            const target = if (self.doc.html_id != none) self.doc.html_id else if (self.stack.items.len > 0) self.stack.items[0] else self.doc.root;
            try self.insertCommentAt(.{ .parent = target }, data);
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
                self.mode = .after_after_body;
                return .done;
            }
        },
        .eof => return .done,
    }
    self.mode = .in_body;
    return .reprocess;
}

pub fn modeInFrameset(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    switch (tok) {
        .text => |data| {
            if (isWhitespaceOnly(data)) {
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
            }
            return .done;
        },
        .comment => |data| {
            try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
            return .done;
        },
        .doctype, .eof => return .done,
        .start_tag => |st| {
            if (std.mem.eql(u8, st.name, "html")) {
                if (self.doc.html_id != none) try self.mergeMissingAttrs(self.doc.html_id, st.attrs);
                return .done;
            }
            if (std.mem.eql(u8, st.name, "frameset")) {
                _ = try self.insertHtmlElement(st.name, st.attrs, st.self_closing);
                return .done;
            }
            if (std.mem.eql(u8, st.name, "frame")) {
                _ = try self.insertHtmlVoidElement(st.name, st.attrs, st.self_closing);
                return .done;
            }
            return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "frameset")) {
                if (self.currentIsHtml("html")) return .done;
                _ = self.popStack();
                if (!self.currentIsHtml("frameset")) self.mode = .after_frameset;
            }
            return .done;
        },
    }
}

pub fn modeAfterFrameset(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    switch (tok) {
        .text => |data| {
            if (isWhitespaceOnly(data)) {
                try self.insertTextAt(self.appropriateInsertionLocation(null), data);
            }
            return .done;
        },
        .comment => |data| {
            try self.insertCommentAt(self.appropriateInsertionLocation(null), data);
            return .done;
        },
        .end_tag => |name| {
            if (std.mem.eql(u8, name, "html")) self.mode = .after_after_frameset;
            return .done;
        },
        else => return .done,
    }
}

pub fn modeAfterAfterBody(self: *Builder, tok: tokenizer.Token, lex: ?*tokenizer.Tokenizer) Error!StepResult {
    switch (tok) {
        .comment => |data| {
            try self.insertCommentAt(.{ .parent = self.doc.root }, data);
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

pub fn modeAfterAfterFrameset(self: *Builder, tok: tokenizer.Token) Error!StepResult {
    switch (tok) {
        .comment => |data| {
            try self.insertCommentAt(.{ .parent = self.doc.root }, data);
            return .done;
        },
        else => return .done,
    }
}
