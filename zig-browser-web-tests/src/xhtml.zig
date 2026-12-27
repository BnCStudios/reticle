//! Writes an XHTML page as HTML that shows the same picture, for references:
//! the engine reads only HTML, and there `<style><![CDATA[` hides the first
//! rule and `<div/>` stays open.
//!
//! What HTML cannot say is left out: a paragraph still ends at a `<div>` in it,
//! and a table gets its `<tbody>`.

const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Error = error{ OutOfMemory, NotWellFormed, UnsupportedXml };

const void_elements = [_][]const u8{ "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr" };
/// HTML reads no references and no markup in these.
const raw_elements = [_][]const u8{ "script", "style" };

/// Chrome shows an error page for a page that is not well-formed, so that has
/// no translation.
pub fn toHtml(arena: Allocator, text: []const u8) Error![]const u8 {
    var writer: Writer = .{ .arena = arena, .text = text };
    // An XML document has no quirks mode, whatever its own doctype says.
    try writer.out.appendSlice(arena, "<!doctype html>");
    try writer.run();
    return writer.out.items;
}

const Writer = struct {
    arena: Allocator,
    text: []const u8,
    pos: usize = 0,
    out: std.ArrayList(u8) = .empty,
    open: std.ArrayList([]const u8) = .empty,
    /// Where the text of the open `<script>` or `<style>` starts in `out`.
    raw_from: ?usize = null,
    has_root: bool = false,

    fn run(self: *Writer) Error!void {
        if (std.mem.startsWith(u8, self.text, "\u{feff}")) self.pos = 3;
        while (self.pos < self.text.len) {
            const rest = self.text[self.pos..];
            if (rest[0] != '<') {
                const end = std.mem.indexOfScalar(u8, rest, '<') orelse rest.len;
                try self.characters(rest[0..end]);
                self.pos += end;
            } else if (std.mem.startsWith(u8, rest, "<!--")) {
                _ = try self.until("<!--", "-->");
            } else if (std.mem.startsWith(u8, rest, "<![CDATA[")) {
                const content = try self.until("<![CDATA[", "]]>");
                if (self.open.items.len == 0) return error.NotWellFormed;
                for (content) |c| try self.literal(c);
            } else if (std.mem.startsWith(u8, rest, "<?")) {
                const instruction = try self.until("<?", "?>");
                if (std.mem.startsWith(u8, instruction, "xml-stylesheet")) return error.UnsupportedXml;
            } else if (std.mem.startsWith(u8, rest, "<!DOCTYPE")) {
                if (self.has_root) return error.NotWellFormed;
                // Its own entities would need a reader of their declarations.
                const doctype = try self.until("<!DOCTYPE", ">");
                if (std.mem.indexOfScalar(u8, doctype, '[') != null) return error.UnsupportedXml;
            } else if (std.mem.startsWith(u8, rest, "</")) {
                try self.endTag(std.mem.trimEnd(u8, try self.until("</", ">"), " \t\r\n"));
            } else {
                try self.startTag();
            }
        }
        if (self.open.items.len > 0 or !self.has_root) return error.NotWellFormed;
    }

    /// The text between `start`, which is here, and the next `end`.
    fn until(self: *Writer, start: []const u8, end: []const u8) Error![]const u8 {
        const from = self.pos + start.len;
        const at = std.mem.indexOfPos(u8, self.text, from, end) orelse return error.NotWellFormed;
        self.pos = at + end.len;
        return self.text[from..at];
    }

    fn startTag(self: *Writer) Error!void {
        const from = self.pos;
        var i = from + 1;
        var quote: ?u8 = null;
        while (i < self.text.len) : (i += 1) {
            const c = self.text[i];
            if (quote) |q| {
                if (c == q) quote = null;
            } else switch (c) {
                '"', '\'' => quote = c,
                '>' => break,
                else => {},
            }
            if (c == '<') return error.NotWellFormed;
        } else return error.NotWellFormed;
        self.pos = i + 1;
        const closed = self.text[i - 1] == '/';
        const inside = self.text[from + 1 .. if (closed) i - 1 else i];
        const name = inside[0 .. std.mem.indexOfAny(u8, inside, " \t\r\n") orelse inside.len];
        if (name.len == 0 or self.raw_from != null or (self.open.items.len == 0 and self.has_root)) return error.NotWellFormed;
        // `<h:div>` is an HTML element in XML and an unknown one in HTML.
        if (std.mem.indexOfScalar(u8, name, ':') != null) return error.UnsupportedXml;
        self.has_root = true;
        try self.out.append(self.arena, '<');
        try self.out.appendSlice(self.arena, inside);
        try self.out.append(self.arena, '>');
        try self.open.append(self.arena, name);
        if (isAny(name, &raw_elements)) self.raw_from = self.out.items.len;
        if (closed) return self.endTag(name);
        // HTML leaves out a line break that is first in these.
        if (isAny(name, &.{ "pre", "textarea", "listing" })) try self.out.append(self.arena, '\n');
    }

    fn endTag(self: *Writer, name: []const u8) Error!void {
        const opened = self.open.pop() orelse return error.NotWellFormed;
        if (!std.mem.eql(u8, opened, name)) return error.NotWellFormed;
        if (self.raw_from) |from| {
            // HTML would end the element there.
            const end = try std.mem.concat(self.arena, u8, &.{ "</", name });
            if (std.ascii.findIgnoreCasePos(self.out.items, from, end) != null) return error.UnsupportedXml;
            self.raw_from = null;
        }
        if (isAny(name, &void_elements)) return;
        try self.out.appendSlice(self.arena, "</");
        try self.out.appendSlice(self.arena, name);
        try self.out.append(self.arena, '>');
    }

    /// Text with references. HTML knows the same names.
    fn characters(self: *Writer, text: []const u8) Error!void {
        if (self.open.items.len == 0) {
            if (std.mem.trim(u8, text, " \t\r\n").len > 0) return error.NotWellFormed;
            return;
        }
        if (self.raw_from == null) return self.out.appendSlice(self.arena, text);
        var i: usize = 0;
        next: while (i < text.len) {
            if (text[i] == '&') {
                for ([_]struct { []const u8, u8 }{ .{ "&amp;", '&' }, .{ "&lt;", '<' }, .{ "&gt;", '>' }, .{ "&quot;", '"' }, .{ "&apos;", '\'' } }) |known| {
                    if (!std.mem.startsWith(u8, text[i..], known[0])) continue;
                    try self.out.append(self.arena, known[1]);
                    i += known[0].len;
                    continue :next;
                }
                return error.UnsupportedXml;
            }
            try self.out.append(self.arena, text[i]);
            i += 1;
        }
    }

    fn literal(self: *Writer, c: u8) Error!void {
        const escaped: []const u8 = if (self.raw_from != null) &.{c} else switch (c) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            else => &.{c},
        };
        try self.out.appendSlice(self.arena, escaped);
    }
};

fn isAny(name: []const u8, names: []const []const u8) bool {
    for (names) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}
