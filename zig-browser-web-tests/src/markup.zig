//! Finds the start tags of a file. It decides which files are tests, so it is
//! independent of the parser that the tests examine.

const std = @import("std");

pub const Attribute = struct { name: []const u8, value: []const u8 };

pub const Tag = struct {
    name: []const u8,
    attributes: []const Attribute,

    pub fn get(self: Tag, name: []const u8) ?[]const u8 {
        for (self.attributes) |a| if (std.mem.eql(u8, a.name, name)) return a.value;
        return null;
    }
};

pub const Scanner = struct {
    arena: std.mem.Allocator,
    text: []const u8,
    /// In XML, names keep their case and `<script/>` has no content.
    xml: bool,
    pos: usize = 0,

    pub fn next(self: *Scanner) error{OutOfMemory}!?Tag {
        while (std.mem.indexOfScalarPos(u8, self.text, self.pos, '<')) |at| {
            const rest = self.text[at..];
            if (std.mem.startsWith(u8, rest, "<!--")) {
                self.pos = self.after(at + 4, "-->");
            } else if (std.mem.startsWith(u8, rest, "<![CDATA[")) {
                self.pos = self.after(at + 9, "]]>");
            } else if (rest.len > 1 and std.ascii.isAlphabetic(rest[1])) {
                return try self.tag(at + 1);
            } else {
                self.pos = at + 1;
            }
        }
        self.pos = self.text.len;
        return null;
    }

    fn after(self: *const Scanner, from: usize, end: []const u8) usize {
        const at = std.mem.indexOfPos(u8, self.text, from, end) orelse return self.text.len;
        return at + end.len;
    }

    fn tag(self: *Scanner, start: usize) !Tag {
        const text = self.text;
        var i = start;
        while (i < text.len and !isSpace(text[i]) and text[i] != '/' and text[i] != '>') i += 1;
        const name = try self.nameOf(text[start..i]);
        var attributes: std.ArrayList(Attribute) = .empty;
        var closed = false;
        while (i < text.len and text[i] != '>') {
            if (isSpace(text[i]) or text[i] == '/') {
                closed = text[i] == '/';
                i += 1;
                continue;
            }
            closed = false;
            const from = i;
            i += 1;
            while (i < text.len and !isSpace(text[i]) and std.mem.indexOfScalar(u8, "=/>", text[i]) == null) i += 1;
            const key = try self.nameOf(text[from..i]);
            var peek = i;
            while (peek < text.len and isSpace(text[peek])) peek += 1;
            var value: []const u8 = "";
            if (peek < text.len and text[peek] == '=') {
                i = peek + 1;
                while (i < text.len and isSpace(text[i])) i += 1;
                if (i < text.len and (text[i] == '"' or text[i] == '\'')) {
                    const end = std.mem.indexOfScalarPos(u8, text, i + 1, text[i]) orelse text.len;
                    value = text[i + 1 .. end];
                    i = @min(end + 1, text.len);
                } else {
                    const first = i;
                    while (i < text.len and !isSpace(text[i]) and text[i] != '>') i += 1;
                    value = text[first..i];
                }
            }
            try attributes.append(self.arena, .{ .name = key, .value = try unescape(self.arena, value) });
        }
        self.pos = @min(i + 1, text.len);
        if (!(self.xml and closed)) for ([_][]const u8{ "script", "style", "title", "textarea" }) |raw| {
            if (std.mem.eql(u8, name, raw)) self.skipContent(raw);
        };
        return .{ .name = name, .attributes = attributes.items };
    }

    fn nameOf(self: *const Scanner, text: []const u8) ![]const u8 {
        return if (self.xml) text else std.ascii.allocLowerString(self.arena, text);
    }

    fn skipContent(self: *Scanner, name: []const u8) void {
        var at = self.pos;
        while (std.mem.indexOfPos(u8, self.text, at, "</")) |end| {
            const rest = self.text[end + 2 ..];
            if (rest.len >= name.len and std.ascii.eqlIgnoreCase(rest[0..name.len], name)) {
                self.pos = end;
                return;
            }
            at = end + 2;
        }
        self.pos = self.text.len;
    }
};

fn isSpace(c: u8) bool {
    return switch (c) {
        ' ', '\t', '\r', '\n', 0x0c => true,
        else => false,
    };
}

fn unescape(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, text, '&') == null) return text;
    const known = [_][2][]const u8{ .{ "&amp;", "&" }, .{ "&lt;", "<" }, .{ "&gt;", ">" }, .{ "&quot;", "\"" }, .{ "&apos;", "'" }, .{ "&#39;", "'" } };
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    outer: while (i < text.len) {
        for (known) |entry| if (std.mem.startsWith(u8, text[i..], entry[0])) {
            try out.appendSlice(arena, entry[1]);
            i += entry[0].len;
            continue :outer;
        };
        try out.append(arena, text[i]);
        i += 1;
    }
    return out.items;
}

pub fn escape(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (text) |c| switch (c) {
        '&' => try out.appendSlice(arena, "&amp;"),
        '<' => try out.appendSlice(arena, "&lt;"),
        '>' => try out.appendSlice(arena, "&gt;"),
        '"' => try out.appendSlice(arena, "&quot;"),
        '\'' => try out.appendSlice(arena, "&#x27;"),
        else => try out.append(arena, c),
    };
    return out.items;
}
