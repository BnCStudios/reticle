//! Non-fetching resolver for the closed single inline, path-target import-map
//! subset. The document/module loader still owns order, CSP, origin, MIME,
//! actual module execution and any resource provenance.
const std = @import("std");
const A = std.mem.Allocator;

const Entry = struct { key: []const u8, target: ?[]const u8 };
pub const Decision = union(enum) { unmapped, blocked, mapped: []const u8 };
pub const Map = struct {
    arena: std.heap.ArenaAllocator,
    entries: []const Entry,

    pub fn parse(gpa: A, raw: []const u8, document_path: []const u8) !Map {
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const alloc = arena.allocator();
        if (!std.mem.startsWith(u8, document_path, "/") or std.mem.endsWith(u8, document_path, "/")) return error.UnprovedImportMapBase;
        try canonical(document_path[1..], false);
        const obj = try std.json.parseFromSliceLeaky(std.json.Value, alloc, raw, .{ .allocate = .alloc_always });
        if (obj != .object or obj.object.count() != 1) return error.UnprovedImportMapShape;
        const imports = obj.object.get("imports") orelse return error.UnprovedImportMapShape;
        if (imports != .object) return error.UnprovedImportMapShape;
        const entries = try alloc.alloc(Entry, imports.object.count());
        var iter = imports.object.iterator();
        for (entries) |*slot| {
            const pair = iter.next().?;
            const key = pair.key_ptr.*;
            try canonical(key, true);
            const target: ?[]const u8 = switch (pair.value_ptr.*) {
                .string => |path| try resolveTarget(alloc, document_path, path),
                .null => null,
                else => return error.UnprovedImportMapTarget,
            };
            if (target) |path| if (isPrefix(key) and !isPrefix(path)) return error.UnprovedImportMapTarget;
            slot.* = .{ .key = key, .target = target };
        }
        return .{ .arena = arena, .entries = entries };
    }

    pub fn deinit(self: *Map) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// Caller owns the returned mapping bytes (supplied result allocator).
    /// No implicit resolution of unknown/relative specifiers in this lane.
    pub fn lookup(self: *const Map, a: A, spec: []const u8) !Decision {
        try canonical(spec, true);
        var best: ?Entry = null;
        for (self.entries) |e| {
            const match = std.mem.eql(u8, e.key, spec) or
                (isPrefix(e.key) and std.mem.startsWith(u8, spec, e.key));
            if (match and (best == null or best.?.key.len < e.key.len)) best = e;
        }
        const e = best orelse return .unmapped;
        const to = e.target orelse return .blocked;
        if (std.mem.eql(u8, e.key, spec)) return .{ .mapped = try a.dupe(u8, to) };
        return .{ .mapped = try std.mem.concat(a, u8, &.{ to, spec[e.key.len..] }) };
    }
};

fn isPrefix(s: []const u8) bool {
    return s.len > 0 and s[s.len - 1] == '/';
}
fn canonical(raw: []const u8, bare: bool) !void {
    const s = if (isPrefix(raw)) raw[0 .. raw.len - 1] else raw;
    if (s.len == 0) return error.UnprovedImportMapPath;
    var segs = std.mem.splitScalar(u8, s, '/');
    while (segs.next()) |p| {
        if (p.len == 0 or std.mem.eql(u8, p, ".") or std.mem.eql(u8, p, "..")) return error.UnprovedImportMapPath;
        for (p) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-' and c != '.' and (!bare or c != '@'))
            return error.UnprovedImportMapPath;
    }
}

fn resolveTarget(a: A, document_path: []const u8, original: []const u8) ![]const u8 {
    var dir = (std.mem.lastIndexOfScalar(u8, document_path, '/') orelse return error.UnprovedImportMapBase) + 1;
    var raw = original;
    if (std.mem.startsWith(u8, raw, "/")) {
        raw = raw[1..];
        dir = 1;
    } else if (std.mem.startsWith(u8, raw, "./")) {
        raw = raw[2..];
    } else if (std.mem.startsWith(u8, raw, "../")) {
        while (std.mem.startsWith(u8, raw, "../")) {
            dir = if (dir == 1) 1 else (std.mem.lastIndexOfScalar(u8, document_path[0 .. dir - 1], '/') orelse return error.UnprovedImportMapBase) + 1;
            raw = raw[3..];
        }
    } else return error.UnprovedImportMapTarget;
    if (raw.len != 0) try canonical(raw, false);
    return std.mem.concat(a, u8, &.{ document_path[0..dir], raw });
}

fn expect(map: *const Map, spec: []const u8, dest: []const u8) !void {
    const a = std.testing.allocator;
    const decision = try map.lookup(a, spec);
    try std.testing.expect(decision == .mapped);
    defer a.free(decision.mapped);
    try std.testing.expectEqualStrings(dest, decision.mapped);
}

test "closed authored path map prefers most specific and retains explicit blocked mapping" {
    const a = std.testing.allocator;
    var map = try Map.parse(a,
        \\{"imports":{"pkg/":"../general/","pkg/core":"./exact.js","pkg/addons/":"/special/","pkg/private":null}}
    , "/a/b/index.html");
    defer map.deinit();
    try expect(&map, "pkg/core", "/a/b/exact.js");
    try expect(&map, "pkg/addons/hello.js", "/special/hello.js");
    try expect(&map, "pkg/other.js", "/a/general/other.js");
    try std.testing.expect((try map.lookup(a, "pkg/private")) == .blocked);
    try std.testing.expectError(error.UnprovedImportMapPath, map.lookup(a, "pkg/../outside.js"));
    try std.testing.expectError(error.UnprovedImportMapTarget, Map.parse(a, "{\"imports\":{\"pkg/\":\"./file.js\"}}", "/index.html"));
    try std.testing.expectError(error.UnprovedImportMapPath, Map.parse(a, "{\"imports\":{\"pkg\":\"//other.example/a.js\"}}", "/index.html"));
    try std.testing.expectError(error.UnprovedImportMapShape, Map.parse(a, "{\"imports\":{},\"scopes\":{}}", "/index.html"));
}
