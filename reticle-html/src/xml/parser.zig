const std = @import("std");
const chars = @import("chars.zig");
const doctype = @import("doctype.zig");
const references = @import("references.zig");
const tags = @import("tags.zig");
const tree = @import("tree.zig");

const Allocator = std.mem.Allocator;
const Document = tree.Document;
const NodeId = tree.NodeId;

/// Browsers show no more than this.
const max_failures = 25;

/// Names and namespaces in a message can be as long as the document.
const max_message_bytes = 1000;

/// Inside of the parser `Stopped` says that the failure is already in the document.
pub const Error = tree.Error || error{Stopped};

pub fn parse(allocator: Allocator, given: []const u8, limits: tree.Limits) tree.Error!Document {
    return parseWith(allocator, given, limits, null);
}

/// Parses what can be inside of an element where these prefixes mean something. The nodes are
/// children of the document.
pub fn parseFragment(allocator: Allocator, given: []const u8, bound: []const tree.Bound, limits: tree.Limits) tree.Error!Document {
    return parseWith(allocator, given, limits, bound);
}

fn parseWith(allocator: Allocator, given: []const u8, limits: tree.Limits, inside: ?[]const tree.Bound) tree.Error!Document {
    if (given.len > limits.max_input_bytes) return error.InputTooLarge;
    var doc: Document = .{ .arena = .init(allocator) };
    errdefer doc.deinit();
    const arena = doc.arena.allocator();
    try doc.nodes.append(arena, .{ .kind = .document });

    var text = given;
    if (std.mem.startsWith(u8, text, "\u{feff}")) text = text[3..];
    if (std.mem.indexOfScalar(u8, text, '\r') != null) text = try withoutReturns(arena, text);
    const bad = chars.findBad(text);
    if (bad) |found| text = text[0..found.at];

    var parser: Parser = .{ .arena = arena, .doc = &doc, .limits = limits, .text = text, .source = text, .bad = bad };
    try parser.bound.put(arena, "xml", tree.namespaces.xml);
    try parser.bound.put(arena, "xmlns", tree.namespaces.xmlns);
    if (inside) |bound| for (bound) |own| try parser.bound.put(arena, own.prefix, own.namespace);
    (if (inside == null) parser.run() else parser.runFragment()) catch |err| switch (err) {
        // The text before a failure that has no node yet is lost, as in Chrome.
        error.Stopped => {},
        else => |other| return other,
    };
    return doc;
}

/// XML 1.0, "end-of-line handling".
fn withoutReturns(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = try .initCapacity(arena, text.len);
    for (text, 0..) |c, i| {
        if (c != '\r') out.appendAssumeCapacity(c) else if (i + 1 == text.len or text[i + 1] != '\n') out.appendAssumeCapacity('\n');
    }
    return out.items;
}

const Open = struct {
    node: NodeId,
    name: []const u8,
    /// How many bindings were changed before it.
    bindings: usize,
    line: usize,
};

pub const Parser = struct {
    /// That of the document.
    arena: Allocator,
    doc: *Document,
    limits: tree.Limits,
    /// What is read now: the document, or the text of an entity.
    text: []const u8,
    pos: usize = 0,
    source: []const u8,
    /// The place in the document while an entity is read.
    outer: ?usize = null,
    /// Why `source` ends before the document does.
    bad: ?chars.Bad,

    open: std.ArrayList(Open) = .empty,
    /// The namespace of each prefix, empty for none. The default has the prefix "".
    bound: std.StringHashMapUnmanaged([]const u8) = .empty,
    bindings: std.ArrayList(tags.Binding) = .empty,
    /// Text that has no node yet.
    pending: std.ArrayList(u8) = .empty,

    counted: struct { at: usize = 0, line: usize = 1 } = .{},

    declarations: doctype.Declarations = .{},
    entity_depth: usize = 0,
    /// How much the document has grown by entities and default attributes.
    expanded: usize = 0,

    fn run(self: *Parser) Error!void {
        if (self.starts("<?xml") and self.pos + 5 < self.text.len and chars.isSpace(self.text[self.pos + 5])) try self.declaration();
        if (self.text.len == 0) return self.stop("Document is empty", .{});
        try self.misc(true);
        if (self.peek() != '<') return self.stop("Start tag expected, '<' not found", .{});
        try tags.startTag(self);
        if (self.open.items.len > 0) {
            try self.content(0);
            if (self.open.items.len > 0) return self.stopAtEnd();
        }
        try self.misc(false);
        if (self.pos < self.text.len or self.bad != null) return self.stop("Extra content at the end of the document", .{});
    }

    fn runFragment(self: *Parser) Error!void {
        while (self.pos < self.text.len) try self.content(0);
        if (self.open.items.len > 0) return self.stopAtEnd();
        if (self.bad != null) return self.stop("Encoding error", .{});
        try self.flushText();
    }

    /// Comments, processing instructions and white space around the root, and the DOCTYPE before it.
    fn misc(self: *Parser, is_before: bool) Error!void {
        var has_doctype = false;
        while (true) {
            _ = self.skipSpace();
            if (self.starts("<!--")) {
                try self.comment();
            } else if (self.starts("<?")) {
                try self.instruction();
            } else if (is_before and !has_doctype and self.starts("<!DOCTYPE")) {
                has_doctype = true;
                try doctype.read(self);
            } else return;
        }
    }

    /// Until the end of the text, or of the element that is open at the level `base`.
    pub fn content(self: *Parser, base: usize) Error!void {
        while (self.pos < self.text.len) {
            switch (self.text[self.pos]) {
                '<' => {
                    const rest = self.text[self.pos..];
                    if (std.mem.startsWith(u8, rest, "</")) {
                        // An entity cannot end what started outside of it.
                        if (self.open.items.len <= base) return self.stop("chunk is not well balanced", .{});
                        try tags.endTag(self);
                        if (self.open.items.len == 0) return;
                    } else if (std.mem.startsWith(u8, rest, "<!--")) {
                        try self.comment();
                    } else if (std.mem.startsWith(u8, rest, "<![CDATA[")) {
                        try self.cdata();
                    } else if (std.mem.startsWith(u8, rest, "<?")) {
                        try self.instruction();
                    } else try tags.startTag(self);
                },
                '&' => try references.inContent(self),
                else => try self.characters(),
            }
        }
    }

    fn characters(self: *Parser) Error!void {
        const rest = self.text[self.pos..];
        const run_text = rest[0 .. std.mem.indexOfAny(u8, rest, "<&") orelse rest.len];
        if (std.mem.indexOf(u8, run_text, "]]>")) |at| {
            try self.pending.appendSlice(self.arena, run_text[0..at]);
            self.pos += at;
            return self.stop("Sequence ']]>' not allowed in content", .{});
        }
        try self.pending.appendSlice(self.arena, run_text);
        self.pos += run_text.len;
    }

    fn cdata(self: *Parser) Error!void {
        self.pos += "<![CDATA[".len;
        const text = try self.until("]]>", "CData section not finished", .{});
        _ = try self.add(.{ .kind = .cdata, .text = text });
    }

    pub fn comment(self: *Parser) Error!void {
        self.pos += "<!--".len;
        const text = try self.until("--", "Comment not terminated", .{});
        if (self.peek() != '>') {
            self.pos -= 2;
            return self.stop("Double hyphen within comment", .{});
        }
        self.pos += 1;
        // Those in the DOCTYPE have no node.
        if (!self.declarations.is_open) _ = try self.add(.{ .kind = .comment, .text = text });
    }

    pub fn instruction(self: *Parser) Error!void {
        self.pos += "<?".len;
        const target = self.name() orelse return self.stop("xmlParsePI : no target name", .{});
        if (std.ascii.eqlIgnoreCase(target, "xml")) return self.stop("XML declaration allowed only at the start of the document", .{});
        const has_space = self.skipSpace();
        if (!has_space and !self.starts("?>")) return self.stop("ParsePI: PI {s} space expected", .{target});
        const text = try self.until("?>", "ParsePI: PI {s} never end ...", .{target});
        if (!self.declarations.is_open) _ = try self.add(.{ .kind = .processing_instruction, .name = target, .text = text });
    }

    /// `<?xml version="1.0" encoding="..." standalone="..."?>`. The host has decoded the document, so
    /// its encoding does not matter any more.
    fn declaration(self: *Parser) Error!void {
        self.pos += "<?xml".len;
        const version = try self.pseudoAttribute("version") orelse return self.stop("Malformed declaration expecting version", .{});
        if (!std.mem.startsWith(u8, version, "1.") or version.len < 3 or !isDigits(version[2..])) return self.stop("Unsupported version '{s}'", .{version});
        if (try self.pseudoAttribute("encoding")) |encoding| {
            if (encoding.len == 0 or !std.ascii.isAlphabetic(encoding[0])) return self.stop("Invalid XML encoding name", .{});
            for (encoding) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "._-", c) == null) return self.stop("Invalid XML encoding name", .{});
        }
        if (try self.pseudoAttribute("standalone")) |standalone| {
            self.declarations.is_standalone = std.mem.eql(u8, standalone, "yes");
            if (!self.declarations.is_standalone and !std.mem.eql(u8, standalone, "no")) return self.stop("standalone accepts only 'yes' or 'no'", .{});
        }
        _ = self.skipSpace();
        if (!self.starts("?>")) return self.stop("parsing XML declaration: '?>' expected", .{});
        self.pos += 2;
    }

    fn pseudoAttribute(self: *Parser, wanted: []const u8) Error!?[]const u8 {
        const start = self.pos;
        if (!self.skipSpace() or !self.starts(wanted)) {
            self.pos = start;
            return null;
        }
        self.pos += wanted.len;
        _ = self.skipSpace();
        if (self.peek() != '=') return self.stop("expected '='", .{});
        self.pos += 1;
        _ = self.skipSpace();
        return try self.quoted("String not started expecting ' or \"", "String not closed expecting \" or '");
    }

    // Reading.

    pub fn peek(self: *const Parser) ?u8 {
        return if (self.pos < self.text.len) self.text[self.pos] else null;
    }

    pub fn starts(self: *const Parser, wanted: []const u8) bool {
        return std.mem.startsWith(u8, self.text[self.pos..], wanted);
    }

    /// Whether there was any.
    pub fn skipSpace(self: *Parser) bool {
        const start = self.pos;
        while (self.pos < self.text.len and chars.isSpace(self.text[self.pos])) self.pos += 1;
        return self.pos > start;
    }

    pub fn name(self: *Parser) ?[]const u8 {
        const len = chars.nameLength(self.text[self.pos..]);
        if (len == 0) return null;
        defer self.pos += len;
        return self.text[self.pos..][0..len];
    }

    /// The text before the next `end`, which is skipped.
    pub fn until(self: *Parser, end: []const u8, comptime missing: []const u8, args: anytype) Error![]const u8 {
        const start = self.pos;
        const at = std.mem.indexOfPos(u8, self.text, start, end) orelse {
            self.pos = self.text.len;
            return self.stop(missing, args);
        };
        self.pos = at + end.len;
        return self.text[start..at];
    }

    /// The text in quotation marks of either kind.
    pub fn quoted(self: *Parser, comptime no_start: []const u8, comptime no_end: []const u8) Error![]const u8 {
        const quote = self.peek() orelse return self.stop(no_start, .{});
        if (quote != '"' and quote != '\'') return self.stop(no_start, .{});
        self.pos += 1;
        return self.until(&.{quote}, no_end, .{});
    }

    // Writing.

    /// Adds a node to the innermost open element, after the text before it.
    pub fn add(self: *Parser, node: tree.Node) Error!NodeId {
        try self.flushText();
        return self.addNode(node);
    }

    fn addNode(self: *Parser, node: tree.Node) tree.Error!NodeId {
        if (self.doc.nodes.items.len >= self.limits.max_nodes) return error.TooManyNodes;
        const open = self.open.items;
        return try self.doc.append(if (open.len > 0) open[open.len - 1].node else 0, node);
    }

    pub fn flushText(self: *Parser) tree.Error!void {
        if (self.pending.items.len == 0) return;
        const text = try self.arena.dupe(u8, self.pending.items);
        self.pending.clearRetainingCapacity();
        _ = try self.addNode(.{ .kind = .text, .text = text });
    }

    /// Adds to what the document has grown by. Libxml2 has the same bound.
    pub fn grow(self: *Parser, bytes: usize) Error!void {
        self.expanded +|= bytes;
        if (self.limits.expanded) |total| total.* +|= bytes;
        if (self.expanded > 1_000_000 and self.expanded / 5 > self.source.len) {
            return self.stop("Maximum entity amplification factor exceeded", .{});
        }
    }

    // Failures.

    pub fn stop(self: *Parser, comptime format: []const u8, args: anytype) Error {
        if (self.bad) |bad| if (self.outer == null and self.pos == self.text.len) {
            if (bad.char) |c| {
                try self.note(true, "PCDATA invalid Char value {d}", .{c});
            } else try self.note(true, "Encoding error", .{});
            return error.Stopped;
        };
        try self.note(true, format, args);
        return error.Stopped;
    }

    /// Of a text that ends while an element is open.
    pub fn stopAtEnd(self: *Parser) Error {
        if (self.bad == null or self.outer != null) try self.flushText();
        const inner = self.open.items[self.open.items.len - 1];
        return self.stop("Premature end of data in tag {s} line {d}", .{ inner.name, inner.line });
    }

    /// Notes what does not stop the parser.
    pub fn complain(self: *Parser, comptime format: []const u8, args: anytype) Error!void {
        return self.note(false, format, args);
    }

    /// Counted from where it was asked for last, as every start tag needs it.
    pub fn line(self: *Parser) usize {
        const at = @min(self.outer orelse self.pos, self.source.len);
        if (at > self.counted.at) {
            self.counted.line += std.mem.count(u8, self.source[self.counted.at..at], "\n");
            self.counted.at = at;
        }
        return self.counted.line;
    }

    fn note(self: *Parser, is_fatal: bool, comptime format: []const u8, args: anytype) Error!void {
        if (self.doc.failures.items.len >= max_failures) return;
        const before = self.source[0..@min(self.outer orelse self.pos, self.source.len)];
        var buffer: [max_message_bytes]u8 = undefined;
        var message: std.Io.Writer = .fixed(&buffer);
        // It ends where the buffer does.
        message.print(format, args) catch {};
        var len = message.end;
        while (!std.unicode.utf8ValidateSlice(buffer[0..len])) len -= 1;
        const line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |at| at + 1 else 0;
        try self.doc.failures.append(self.arena, .{
            .line = self.line(),
            .column = 1 + (std.unicode.utf8CountCodepoints(before[line_start..]) catch before.len - line_start),
            .message = try self.arena.dupe(u8, buffer[0..len]),
            .is_fatal = is_fatal,
        });
    }
};

fn isDigits(text: []const u8) bool {
    for (text) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}
