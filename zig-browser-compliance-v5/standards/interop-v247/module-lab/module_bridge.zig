//! Detached import discovery for one authenticated, local module response.
//! Closed declaration subset only; no graph loading, runtime, or WebGL.
const std = @import("std");
const import_map = @import("import_map.zig");

const A = std.mem.Allocator;
const held = error.UnprovedModuleDeclaration;
const max_bytes = 8192;
const max_declarations = 16;
const whitespace = " \t\r\n\x0c";

pub const Pin = struct { route: []const u8, sha256: [32]u8, len: usize };
pub const Observed = struct { route: []const u8, status: u16, mime: []const u8, bytes: []const u8 };
pub const Import = struct { binding: []const u8, specifier: []const u8, route: []const u8 };
pub const Declaration = union(enum) { namespace_import: Import, export_const: []const u8 };
pub const Roster = struct {
    arena: std.heap.ArenaAllocator,
    source_route: []const u8,
    source_sha256: [32]u8,
    declarations: []const Declaration,

    pub fn deinit(self: *Roster) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

fn digest(bytes: []const u8) [32]u8 {
    var result: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &result, .{});
    return result;
}

fn validRoute(route: []const u8) bool {
    if (route.len < 2 or route.len > 512 or route[0] != '/' or route[route.len - 1] == '/') return false;
    var walk = std.mem.splitScalar(u8, route[1..], '/');
    while (walk.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        for (part) |c| {
            if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_' and c != '.') return false;
        }
    }
    return true;
}

/// A caller supplies an authenticated archived byte receipt and this typed
/// result never grants authority to fetch any returned route. Unknown syntax
/// anywhere rejects the entire module rather than yielding a prefix roster.
pub fn discover(gpa: A, requested_route: []const u8, pin: Pin, seen: Observed, map: *const import_map.Map) !Roster {
    if (!validRoute(requested_route) or !std.mem.eql(u8, requested_route, pin.route) or
        !std.mem.eql(u8, requested_route, seen.route)) return error.UnprovedModuleArchiveRoute;
    if (seen.status != 200 or
        (!std.ascii.eqlIgnoreCase(seen.mime, "text/javascript") and
            !std.ascii.eqlIgnoreCase(seen.mime, "application/javascript")) or
        pin.len == 0 or pin.len > max_bytes or seen.bytes.len != pin.len)
        return error.UnprovedModuleArchiveResponse;
    if (!std.mem.eql(u8, &pin.sha256, &digest(seen.bytes))) return error.UnprovedModuleArchiveDigest;
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    var reader: Lexer = .{ .raw = seen.bytes };
    var declarations: std.ArrayList(Declaration) = .empty;
    while (true) {
        reader.skip();
        if (reader.raw.len == 0) break;
        if (declarations.items.len == max_declarations) return held;
        const tag = try reader.identifier();
        const is_import = std.mem.eql(u8, tag, "import");
        if (is_import) {
            try reader.symbol('*');
            try reader.keyword("as");
        } else if (std.mem.eql(u8, tag, "export")) {
            try reader.keyword("const");
        } else return held;
        const binding = try reader.identifier();
        if (!bindingAllowed(binding)) return held;
        for (declarations.items) |prior| {
            const name = switch (prior) {
                .namespace_import => |entry| entry.binding,
                .export_const => |name| name,
            };
            if (std.mem.eql(u8, name, binding)) return held;
        }
        const own = try a.dupe(u8, binding);
        if (is_import) {
            try reader.keyword("from");
            const specifier = try reader.literal();
            try reader.symbol(';');
            const ie = try map.lookup(a, specifier);
            if (ie != .mapped or !validRoute(ie.mapped)) return error.UnprovedModuleArchiveRoute;
            try declarations.append(a, .{ .namespace_import = .{ .binding = own, .specifier = try a.dupe(u8, specifier), .route = ie.mapped } });
        } else {
            try reader.symbol('=');
            try reader.decimal();
            try reader.symbol(';');
            try declarations.append(a, .{ .export_const = own });
        }
    }
    return .{ .arena = arena, .source_route = try a.dupe(u8, requested_route), .source_sha256 = pin.sha256, .declarations = try declarations.toOwnedSlice(a) };
}

fn bindingAllowed(name: []const u8) bool {
    for ([_][]const u8{
        "arguments", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default",
        "delete", "do", "else", "enum", "eval", "export", "extends", "false", "finally", "for", "function",
        "if", "implements", "import", "in", "instanceof", "interface", "let", "new", "null", "package",
        "private", "protected", "public", "return", "static", "super", "switch", "this", "throw", "true",
        "try", "typeof", "var", "void", "while", "with", "yield",
    }) |bad| if (std.mem.eql(u8, name, bad)) return false;
    return true;
}

const Lexer = struct {
    raw: []const u8,

    fn skip(self: *Lexer) void {
        self.raw = std.mem.trimStart(u8, self.raw, whitespace);
    }

    fn identifier(self: *Lexer) ![]const u8 {
        self.skip();
        if (self.raw.len == 0 or !initial(self.raw[0])) return held;
        var pos: usize = 1;
        while (pos < self.raw.len and (initial(self.raw[pos]) or std.ascii.isDigit(self.raw[pos]))) : (pos += 1) {}
        if (pos > 128) return held;
        const value = self.raw[0..pos];
        self.raw = self.raw[pos..];
        return value;
    }

    fn initial(c: u8) bool {
        return std.ascii.isAlphabetic(c) or c == '_' or c == '$';
    }

    fn keyword(self: *Lexer, want: []const u8) !void {
        if (!std.mem.eql(u8, try self.identifier(), want)) return held;
    }

    fn symbol(self: *Lexer, want: u8) !void {
        self.skip();
        if (self.raw.len == 0 or self.raw[0] != want) return held;
        self.raw = self.raw[1..];
    }

    fn literal(self: *Lexer) ![]const u8 {
        self.skip();
        if (self.raw.len == 0 or (self.raw[0] != '"' and self.raw[0] != '\'')) return held;
        const end = std.mem.indexOfScalarPos(u8, self.raw, 1, self.raw[0]) orelse return held;
        const value = self.raw[1..end];
        if (value.len == 0 or value.len > 256) return held;
        for (value) |c| if (c <= ' ' or c >= 0x7f or c == '\\') return held;
        self.raw = self.raw[end + 1 ..];
        return value;
    }

    fn decimal(self: *Lexer) !void {
        self.skip();
        var pos: usize = 0;
        while (pos < self.raw.len and std.ascii.isDigit(self.raw[pos])) : (pos += 1) {}
        if (pos == 0 or (pos > 1 and self.raw[0] == '0')) return held;
        _ = std.fmt.parseInt(u32, self.raw[0..pos], 10) catch return held;
        self.raw = self.raw[pos..];
    }
};

const fixture_route = "/examples/example.js";
fn authored(body: []const u8, map: *const import_map.Map) !Roster {
    return discover(std.testing.allocator, fixture_route, .{ .route = fixture_route, .sha256 = digest(body), .len = body.len },
        .{ .route = fixture_route, .status = 200, .mime = "text/javascript", .bytes = body }, map);
}

test "sealed local source resolves exact and longest namespace paths without executing exports" {
    const a = std.testing.allocator;
    var map = try import_map.Map.parse(a, "{\"imports\":{\"lib\":\"./base.js\",\"lib/\":\"./deps/\",\"lib/extras/\":\"/special/\"}}", "/examples/index.html");
    defer map.deinit();
    var held_body = [_]u8{
        'e', 'x', 'p', 'o', 'r', 't', ' ', 'c', 'o', 'n', 's', 't', ' ', 'x', '=', '7', ';',
    };
    var copied = try authored(&held_body, &map);
    defer copied.deinit();
    @memset(&held_body, ' ');
    try std.testing.expectEqualStrings("x", copied.declarations[0].export_const);
    const source = "import * as base from 'lib';\nexport const ready=1;\nimport * as more from \"lib/extras/a.js\";";
    var roster = try authored(source, &map);
    defer roster.deinit();
    try std.testing.expectEqualStrings(fixture_route, roster.source_route);
    try std.testing.expectEqual(@as(usize, 3), roster.declarations.len);
    try std.testing.expectEqualStrings("/examples/base.js", roster.declarations[0].namespace_import.route);
    try std.testing.expectEqualStrings("ready", roster.declarations[1].export_const);
    try std.testing.expectEqualStrings("/special/a.js", roster.declarations[2].namespace_import.route);
}

test "all module receipt fields verify before discovery; invalid or unsupported source cannot leak a prefix" {
    const a = std.testing.allocator;
    var map = try import_map.Map.parse(a, "{\"imports\":{\"lib\":\"./base.js\",\"off\":null}}", "/examples/index.html");
    defer map.deinit();
    const body = "import * as base from 'lib';";
    const pin: Pin = .{ .route = fixture_route, .sha256 = digest(body), .len = body.len };
    const wire: Observed = .{ .route = fixture_route, .status = 200, .mime = "text/javascript", .bytes = body };
    var edit = wire;
    edit.route = "/examples/other.js";
    try std.testing.expectError(error.UnprovedModuleArchiveRoute, discover(a, fixture_route, pin, edit, &map));
    edit = wire;
    edit.status = 404;
    try std.testing.expectError(error.UnprovedModuleArchiveResponse, discover(a, fixture_route, pin, edit, &map));
    edit = wire;
    edit.mime = "text/html";
    try std.testing.expectError(error.UnprovedModuleArchiveResponse, discover(a, fixture_route, pin, edit, &map));
    var wrong_pin = pin;
    wrong_pin.len += 1;
    try std.testing.expectError(error.UnprovedModuleArchiveResponse, discover(a, fixture_route, wrong_pin, wire, &map));
    wrong_pin = pin;
    wrong_pin.sha256[0] ^= 1;
    try std.testing.expectError(error.UnprovedModuleArchiveDigest, discover(a, fixture_route, wrong_pin, wire, &map));
    try std.testing.expectError(error.UnprovedModuleArchiveRoute, authored("import * as nope from 'off';", &map));
    try std.testing.expectError(error.UnprovedModuleArchiveRoute, authored("import * as unknown from 'missing';", &map));
    for ([_][]const u8{
        body ++ " export const base=1;",
        body ++ " export const eval=1;",
        body ++ " export const leading=010;",
        body ++ " console.log(base);",
        "import('lib');",
    }) |not_in_profile| try std.testing.expectError(held, authored(not_in_profile, &map));
}
