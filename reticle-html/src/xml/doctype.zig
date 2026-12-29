//! `<!DOCTYPE ...>` with the declarations in it. Only what a parser that does not validate has to know
//! is kept. Declarations in other files, and those that parameter entities stand for, are not read, as
//! in Chrome.

const std = @import("std");
const chars = @import("chars.zig");
const parser_mod = @import("parser.zig");
const references = @import("references.zig");

const Error = parser_mod.Error;
const Parser = parser_mod.Parser;

/// HTML, "parsing XHTML documents": with one of these the names of HTML's entities are known.
const html_public_ids = [_][]const u8{
    "-//W3C//DTD XHTML 1.0 Transitional//EN",
    "-//W3C//DTD XHTML 1.1//EN",
    "-//W3C//DTD XHTML 1.0 Strict//EN",
    "-//W3C//DTD XHTML 1.0 Frameset//EN",
    "-//W3C//DTD XHTML Basic 1.0//EN",
    "-//W3C//DTD XHTML 1.1 plus MathML 2.0//EN",
    "-//W3C//DTD XHTML 1.1 plus MathML 2.0 plus SVG 1.1//EN",
    "-//W3C//DTD MathML 2.0//EN",
    "-//WAPFORUM//DTD XHTML Mobile 1.0//EN",
};

pub const Attribute = struct {
    name: []const u8,
    /// Of the type CDATA, so spaces in it count.
    is_plain: bool,
    default: ?[]const u8,
};

/// What the document says of itself before its root.
pub const Declarations = struct {
    entities: std.StringHashMapUnmanaged(references.Entity) = .empty,
    /// By element.
    attributes: std.StringHashMapUnmanaged(std.ArrayList(Attribute)) = .empty,
    has_html_names: bool = false,
    is_standalone: bool = false,
    /// There are declarations that nobody has read.
    has_others: bool = false,
    /// While it is read.
    is_open: bool = false,

    /// Whether an entity without a declaration here has none anywhere.
    pub fn isComplete(self: *const Declarations) bool {
        return self.is_standalone or !self.has_others;
    }

    pub fn attributesOf(self: *const Declarations, element: []const u8) []const Attribute {
        return if (self.attributes.getPtr(element)) |list| list.items else &.{};
    }

    pub fn attribute(self: *const Declarations, element: []const u8, name: []const u8) ?*const Attribute {
        for (self.attributesOf(element)) |*known| if (std.mem.eql(u8, known.name, name)) return known;
        return null;
    }
};

pub fn read(self: *Parser) Error!void {
    self.pos += "<!DOCTYPE".len;
    try space(self, "'DOCTYPE'");
    const name = self.name() orelse return self.stop("xmlParseDocTypeDecl : no DOCTYPE name !", .{});
    const has_space = self.skipSpace();
    const ids = (if (has_space) try externalId(self, false) else null) orelse Ids{};
    if (ids.system) |_| self.declarations.has_others = true;
    if (ids.public) |public| for (html_public_ids) |known| if (std.mem.eql(u8, known, public)) {
        self.declarations.has_html_names = true;
    };
    _ = self.skipSpace();
    self.declarations.is_open = true;
    if (self.peek() == '[') {
        self.pos += 1;
        try subset(self);
        _ = self.skipSpace();
    }
    self.declarations.is_open = false;
    if (self.peek() != '>') return self.stop("DOCTYPE improperly terminated", .{});
    self.pos += 1;
    _ = try self.add(.{ .kind = .doctype, .name = name, .public_id = ids.public orelse "", .system_id = ids.system orelse "" });
}

fn space(self: *Parser, comptime after: []const u8) Error!void {
    if (!self.skipSpace()) return self.stop("Space required after " ++ after, .{});
}

const Ids = struct { public: ?[]const u8 = null, system: ?[]const u8 = null };

/// Null if there is none here. Only a notation can do without the second part of `PUBLIC`.
fn externalId(self: *Parser, is_notation: bool) Error!?Ids {
    if (self.starts("SYSTEM")) {
        self.pos += "SYSTEM".len;
        try space(self, "'SYSTEM'");
        return .{ .system = try self.quoted("SystemLiteral \" or ' expected", "Unfinished System or Public ID \" or ' expected") };
    }
    if (!self.starts("PUBLIC")) return null;
    self.pos += "PUBLIC".len;
    try space(self, "'PUBLIC'");
    const public = try self.quoted("PubidLiteral \" or ' expected", "Unfinished System or Public ID \" or ' expected");
    for (public) |c| if (!isPublicIdChar(c)) return self.stop("xmlParsePubidLiteral: invalid character", .{});
    const has_space = self.skipSpace();
    if (is_notation and self.peek() == '>') return .{ .public = try oneLine(self, public) };
    if (!has_space) return self.stop("Space required after the Public Identifier", .{});
    const system = try self.quoted("SystemLiteral \" or ' expected", "Unfinished System or Public ID \" or ' expected");
    return .{ .public = try oneLine(self, public), .system = system };
}

fn isPublicIdChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, " \n-'()+,./:=?;!*#@$_%", c) != null;
}

fn oneLine(self: *Parser, text: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = try .initCapacity(self.arena, text.len);
    var words = std.mem.tokenizeAny(u8, text, " \n");
    while (words.next()) |word| {
        if (out.items.len > 0) out.appendAssumeCapacity(' ');
        out.appendSliceAssumeCapacity(word);
    }
    return out.items;
}

fn subset(self: *Parser) Error!void {
    while (true) {
        _ = self.skipSpace();
        if (self.peek() == ']') break;
        if (self.starts("<!--")) {
            try self.comment();
        } else if (self.starts("<?")) {
            try self.instruction();
        } else if (self.peek() == '%') {
            self.pos += 1;
            _ = self.name() orelse return self.stop("PEReference: no name", .{});
            if (self.peek() != ';') return self.stop("PEReference: expecting ';'", .{});
            self.pos += 1;
            self.declarations.has_others = true;
        } else if (self.starts("<!ENTITY")) {
            try entity(self);
        } else if (self.starts("<!ATTLIST")) {
            try attributeList(self);
        } else if (self.starts("<!NOTATION")) {
            self.pos += "<!NOTATION".len;
            try space(self, "'<!NOTATION'");
            _ = self.name() orelse return self.stop("NOTATION: Name expected here", .{});
            try space(self, "the NOTATION name'");
            _ = try externalId(self, true) orelse return self.stop("NOTATION: ExternalID expected", .{});
            try end(self);
        } else if (self.starts("<!ELEMENT")) {
            try elementType(self);
        } else return self.stop("internal error: xmlParseInternalSubset: error detected in Markup declaration", .{});
    }
    self.pos += 1;
}

fn end(self: *Parser) Error!void {
    _ = self.skipSpace();
    if (self.peek() != '>') return self.stop("Markup declaration not terminated", .{});
    self.pos += 1;
}

/// What an element may contain is only for those who validate.
fn elementType(self: *Parser) Error!void {
    self.pos += "<!ELEMENT".len;
    try space(self, "'ELEMENT'");
    _ = self.name() orelse return self.stop("xmlParseElementDecl: no name for Element", .{});
    try space(self, "the element name");
    const start = self.pos;
    while (self.peek()) |c| : (self.pos += 1) {
        if (!chars.isSpace(c) and c < 0x80 and !std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "()|,?*+#:_-.", c) == null) break;
    }
    if (self.pos == start) return self.stop("xmlParseElementContentDecl : EMPTY, ANY or '(' expected", .{});
    try end(self);
}

fn entity(self: *Parser) Error!void {
    self.pos += "<!ENTITY".len;
    try space(self, "'<!ENTITY'");
    const is_parameter = self.peek() == '%';
    if (is_parameter) {
        self.pos += 1;
        try space(self, "'%'");
    }
    const name = self.name() orelse return self.stop("xmlParseEntityDecl: no name", .{});
    try space(self, "the entity name");
    var made: references.Entity = .{ .text = null };
    if (self.peek() == '"' or self.peek() == '\'') {
        const raw = try self.quoted("EntityValue: \" or ' expected", "EntityValue: \" or ' expected");
        made.text = try references.entityValue(self, raw);
    } else {
        _ = try externalId(self, false) orelse return self.stop("EntityValue: \" or ' expected", .{});
        if (self.skipSpace() and !is_parameter and self.starts("NDATA")) {
            self.pos += "NDATA".len;
            try space(self, "'NDATA'");
            _ = self.name() orelse return self.stop("xmlParseEntityDecl: no notation name", .{});
            made.is_unparsed = true;
        }
    }
    try end(self);
    if (is_parameter) return;
    // The first declaration counts.
    const entry = try self.declarations.entities.getOrPut(self.arena, name);
    if (!entry.found_existing) entry.value_ptr.* = made;
}

const types = [_][]const u8{ "CDATA", "IDREFS", "IDREF", "ID", "ENTITIES", "ENTITY", "NMTOKENS", "NMTOKEN" };

fn attributeList(self: *Parser) Error!void {
    self.pos += "<!ATTLIST".len;
    try space(self, "'<!ATTLIST'");
    const element = self.name() orelse return self.stop("ATTLIST: no name for Element", .{});
    const entry = try self.declarations.attributes.getOrPut(self.arena, element);
    if (!entry.found_existing) entry.value_ptr.* = .empty;
    while (true) {
        const has_space = self.skipSpace();
        if (self.peek() == '>') break;
        if (!has_space) return self.stop("Space required after the attribute list name", .{});
        const name = self.name() orelse return self.stop("ATTLIST: no name for Attribute", .{});
        try space(self, "the attribute name");
        const is_plain = try attributeType(self);
        try space(self, "the attribute type");
        const default = try defaultValue(self, is_plain);
        for (entry.value_ptr.items) |known| {
            if (std.mem.eql(u8, known.name, name)) break;
        } else {
            if (entry.value_ptr.items.len >= self.limits.max_attributes) return error.TooManyAttributes;
            try entry.value_ptr.append(self.arena, .{ .name = name, .is_plain = is_plain, .default = default });
        }
    }
    self.pos += 1;
}

/// Whether it is CDATA.
fn attributeType(self: *Parser) Error!bool {
    for (types, 0..) |known, i| if (self.starts(known)) {
        self.pos += known.len;
        return i == 0;
    };
    if (self.starts("NOTATION")) {
        self.pos += "NOTATION".len;
        try space(self, "'NOTATION'");
    }
    if (self.peek() != '(') return self.stop("'(' required to start ATTLIST enumeration", .{});
    self.pos += 1;
    while (true) {
        _ = self.skipSpace();
        const start = self.pos;
        while (self.pos < self.text.len) {
            // A name token is a name that can start with any of its characters.
            const step = std.unicode.utf8ByteSequenceLength(self.text[self.pos]) catch break;
            const c = std.unicode.utf8Decode(self.text[self.pos..][0..step]) catch break;
            if (!chars.isNamePart(c)) break;
            self.pos += step;
        }
        if (self.pos == start) return self.stop("NmToken expected in ATTLIST enumeration", .{});
        _ = self.skipSpace();
        const c = self.peek();
        if (c != '|' and c != ')') return self.stop("')' required to finish ATTLIST enumeration", .{});
        self.pos += 1;
        if (c == ')') return false;
    }
}

fn defaultValue(self: *Parser, is_plain: bool) Error!?[]const u8 {
    for ([_][]const u8{ "#REQUIRED", "#IMPLIED" }) |known| if (self.starts(known)) {
        self.pos += known.len;
        return null;
    };
    if (self.starts("#FIXED")) {
        self.pos += "#FIXED".len;
        try space(self, "'#FIXED'");
    }
    const raw = try self.quoted("AttValue: \" or ' expected", "AttValue: ' expected");
    return try references.attributeValue(self, raw, is_plain);
}
