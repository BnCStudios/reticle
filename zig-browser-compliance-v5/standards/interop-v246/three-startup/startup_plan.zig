//! Inert typed startup declaration roster. No fetch, JS execution, timing,
//! event loop, module graph, navigation, or DOM mutation is implemented here.
const std = @import("std");
const tree = @import("browser_tree");
const import_map = @import("import_map.zig");

const A = std.mem.Allocator;
const html_namespace = "http://www.w3.org/1999/xhtml";
const held = error.UnprovedStartupDeclaration;
const max_document = 32 * 1024;
const max_script_source = 16 * 1024;
const max_declarations = 8;
const space = " \t\n\r\x0c";

pub const Kind = enum { classic_inline, import_map, module, inert_json };
pub const Declaration = struct { kind: Kind, authored_at: usize, source: []const u8 };
pub const NamespaceImport = struct {
    local: []const u8,
    specifier: []const u8,
    route: []const u8,
    /// Completely unparsed and cannot authorize further dependencies.
    unparsed_tail: []const u8,
};

pub const Plan = struct {
    arena: std.heap.ArenaAllocator,
    declarations: []const Declaration,
    first_import: ?NamespaceImport,
    document_sha256: [32]u8,

    pub fn deinit(plan: *Plan) void {
        plan.arena.deinit();
        plan.* = undefined;
    }
};

fn digest(bytes: []const u8) [32]u8 {
    var result: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &result, .{});
    return result;
}

pub fn collect(gpa: A, bytes: []const u8, pin: [32]u8, document_path: []const u8) !Plan {
    if (bytes.len == 0 or bytes.len > max_document) return held;
    if (!std.mem.eql(u8, &digest(bytes), &pin)) return error.StartupDocumentDigestMismatch;
    if (!std.unicode.utf8ValidateSlice(bytes)) return held;
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const rows = try tree.parseDom(a, bytes, .{ .bytes = max_document, .nodes = 1024, .depth = 64 });
    var out: std.ArrayList(Declaration) = .empty;
    var remaining: usize = max_script_source;
    var prior: ?usize = null;
    var map: ?import_map.Map = null;
    defer if (map) |*m| m.deinit();
    var first_import: ?NamespaceImport = null;
    for (rows, 0..) |row, index| {
        if (row.kind != .element) continue;
        const is_html = std.mem.eql(u8, row.namespace orelse "", html_namespace);
        if (is_html and std.ascii.eqlIgnoreCase(row.value, "noscript")) return held;
        if (is_html and std.ascii.eqlIgnoreCase(row.value, "base")) {
            for (row.attributes) |attr| if (std.ascii.eqlIgnoreCase(attr.name, "href")) return held;
        }
        if (!std.ascii.eqlIgnoreCase(row.value, "script")) continue;
        if (!is_html or row.origin != .authored or out.items.len == max_declarations) return held;
        const tag = row.start_tag orelse return held;
        if (prior) |at| if (tag.start <= at) return held;
        prior = tag.start;
        const k = try kind(row.attributes);
        const raw = try rawBody(rows, index);
        if (raw.len > remaining) return held;
        const source = try a.dupe(u8, raw);
        remaining -= source.len;
        switch (k) {
            .import_map => {
                if (map != null or first_import != null) return held;
                map = try import_map.Map.parse(a, source, document_path);
            },
            .module => {
                if (first_import != null or map == null) return held;
                var read: Lexer = .{ .rest = source };
                try read.keyword("import");
                try read.symbol('*');
                try read.keyword("as");
                const local = try read.identifier();
                try read.keyword("from");
                const specifier = try read.literal();
                try read.symbol(';');
                const route = try map.?.lookup(a, specifier);
                if (route != .mapped) return error.UnprovedStartupModuleRoute;
                first_import = .{ .local = local, .specifier = specifier, .route = route.mapped, .unparsed_tail = read.rest };
            },
            .classic_inline, .inert_json => {},
        }
        try out.append(a, .{ .kind = k, .authored_at = tag.start, .source = source });
    }
    return .{ .arena = arena, .declarations = try out.toOwnedSlice(a), .first_import = first_import, .document_sha256 = pin };
}

fn rawBody(rows: []const tree.DomRow, script: usize) ![]const u8 {
    if (script + 1 == rows.len or rows[script + 1].parent != @as(u16, @intCast(script))) return "";
    const child = rows[script + 1];
    if (child.kind != .text or (script + 2 < rows.len and rows[script + 2].parent == @as(u16, @intCast(script)))) return held;
    return child.value;
}

fn kind(attrs: []const tree.Attribute) !Kind {
    var raw_type: ?[]const u8 = null;
    for (attrs) |attr| {
        if (attr.namespace != null) return held;
        if (std.mem.eql(u8, attr.name, "type")) {
            if (raw_type != null) return held;
            raw_type = attr.value;
        } else if (!std.mem.eql(u8, attr.name, "id") and !std.mem.eql(u8, attr.name, "class")) {
            // Deny external/defer/CSP- or policy-sensitive scheduling, even if
            // it is ignored for a different branch of full HTML preparation.
            return held;
        }
    }
    const raw = raw_type orelse return .classic_inline;
    if (raw.len == 0) return .classic_inline;
    const value = std.mem.trim(u8, raw, space);
    if (std.ascii.eqlIgnoreCase(value, "text/javascript") or std.ascii.eqlIgnoreCase(value, "application/javascript")) return .classic_inline;
    if (std.ascii.eqlIgnoreCase(value, "importmap")) return .import_map;
    if (std.ascii.eqlIgnoreCase(value, "module")) return .module;
    if (std.ascii.eqlIgnoreCase(value, "application/json") or std.ascii.eqlIgnoreCase(value, "application/ld+json")) return .inert_json;
    return held;
}

const Lexer = struct {
    rest: []const u8,

    fn consumeWhitespace(self: *Lexer) void {
        self.rest = std.mem.trimStart(u8, self.rest, space);
    }

    fn initial(c: u8) bool {
        return std.ascii.isAlphabetic(c) or c == '$' or c == '_';
    }

    fn identifier(self: *Lexer) ![]const u8 {
        self.consumeWhitespace();
        if (self.rest.len == 0 or !initial(self.rest[0])) return held;
        var i: usize = 1;
        while (i < self.rest.len and (initial(self.rest[i]) or std.ascii.isDigit(self.rest[i]))) : (i += 1) {}
        const id = self.rest[0..i];
        self.rest = self.rest[i..];
        return id;
    }

    fn keyword(self: *Lexer, expected: []const u8) !void {
        if (!std.mem.eql(u8, try self.identifier(), expected)) return held;
    }

    fn symbol(self: *Lexer, expected: u8) !void {
        self.consumeWhitespace();
        if (self.rest.len == 0 or self.rest[0] != expected) return held;
        self.rest = self.rest[1..];
    }

    fn literal(self: *Lexer) ![]const u8 {
        self.consumeWhitespace();
        if (self.rest.len == 0 or (self.rest[0] != '\'' and self.rest[0] != '"')) return held;
        const quote = self.rest[0];
        const end = std.mem.indexOfScalarPos(u8, self.rest, 1, quote) orelse return held;
        const contents = self.rest[1..end];
        if (contents.len == 0 or contents.len > 256) return held;
        for (contents) |c| if (c <= ' ' or c >= 0x7f or c == '\\') return held;
        self.rest = self.rest[end + 1 ..];
        return contents;
    }
};

test "inert template script absent, classic and inert JSON are distinct and raw entity not decoded" {
    const a = std.testing.allocator;
    const doc =
        "<template><script src=ignored.js></script></template>" ++
        "<script class=plain> const raw='&amp;'; </script>" ++
        "<script type=application/json>{\"data\":true}</script>";
    var seen = try collect(a, doc, digest(doc), "/proof/index.html");
    defer seen.deinit();
    try std.testing.expectEqual(@as(usize, 2), seen.declarations.len);
    try std.testing.expectEqual(Kind.classic_inline, seen.declarations[0].kind);
    try std.testing.expectEqualStrings(" const raw='&amp;'; ", seen.declarations[0].source);
    try std.testing.expectEqual(Kind.inert_json, seen.declarations[1].kind);
    try std.testing.expect(seen.first_import == null);
}

test "startup roster rejects mistaken document identity, loading attributes and ambiguous order" {
    const a = std.testing.allocator;
    const docs = [_][]const u8{
        "<script src=external.js></script>",
        "<base href=/other/><script>1</script>",
        "<noscript><script>bad()</script></noscript>",
        "<script type=module>import * as x from 'pkg';</script>",
        "<script type=importmap>{\"imports\":{}}</script><script type=importmap>{\"imports\":{}}</script>",
        "<svg><script>1</script></svg>",
    };
    for (docs) |doc| try std.testing.expectError(held, collect(a, doc, digest(doc), "/proof/index.html"));
    try std.testing.expectError(error.StartupDocumentDigestMismatch, collect(a, docs[0], @splat(0), "/proof/index.html"));
    const blocked = "<script type=importmap>{\"imports\":{\"pkg\":null}}</script><script type=module>import * as x from 'pkg';</script>";
    try std.testing.expectError(error.UnprovedStartupModuleRoute, collect(a, blocked, digest(blocked), "/proof/index.html"));
}
