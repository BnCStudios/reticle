//! What the style sheets of a document import: CSS Cascade, "importing style sheets". The files are asked
//! for one after the other, and apply when all of them are there. `sheets.zig` says when to look for them.

const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");
const loads_mod = @import("loads.zig");
const Encoding = @import("net").charset.Encoding;

const Allocator = std.mem.Allocator;
const NodeId = dom_runtime_mod.NodeId;
const Name = css_mod.StyleCache.Name;

/// More than these are left out, so that sheets that import each other again and again come to an end.
const max_files = 256;
const max_parts = 1024;
const max_depth = 32;
const max_bytes = css_mod.StyleCache.max_total_bytes;

/// The numbers of `Name.owner` from here on are for imported sheets.
const first_name: u64 = 1 << 40;

/// A sheet that comes before the rules of the sheet that imports it.
pub const Part = struct {
    text: []const u8,
    /// Where the text came from, or empty for a statement without addresses.
    base: []const u8,
    /// As `StyleCache.acquireImport` takes them.
    layers: ?[]const u8,
    /// The lists of media queries around it. All have to match.
    media: []const []const u8,
    name: Name,
};

const File = struct {
    text: []const u8,
    /// Where it came from, after redirects.
    url: []const u8,
    rules: ?[]const Rule = null,
};

/// Only what the walk needs. The parser and the text of the outer sheet can both go away.
const Rule = union(enum) {
    statement: []const u8,
    import: struct { url: []const u8, layer: ?[]const u8, media: ?[]const u8 },
};

/// Of one element.
const Imports = struct {
    arena: std.heap.ArenaAllocator,
    /// By the address that was asked for. Null for one that did not come.
    files: std.StringHashMapUnmanaged(?File) = .empty,
    root: ?[]const Rule = null,
    bytes: usize = 0,
    full: bool = false,
    parts: []const Part = &.{},
    /// `sheet_version` of the element when all was there.
    version: ?u32 = null,
    is_file_missing: bool = false,
};

pub const Table = struct {
    of: std.AutoHashMapUnmanaged(NodeId, *Imports) = .empty,
    next_name: u64 = first_name,
    bytes: usize = 0,

    pub fn clear(self: *Table, allocator: Allocator) void {
        var all = self.of.valueIterator();
        while (all.next()) |imports| destroy(allocator, imports.*);
        self.of.clearRetainingCapacity();
        self.bytes = 0;
    }

    pub fn deinit(self: *Table, allocator: Allocator) void {
        self.clear(allocator);
        self.of.deinit(allocator);
        self.* = undefined;
    }

    fn destroy(allocator: Allocator, imports: *Imports) void {
        imports.arena.deinit();
        allocator.destroy(imports);
    }

    pub fn drop(self: *Table, allocator: Allocator, id: NodeId) void {
        if (self.of.fetchRemove(id)) |entry| {
            self.bytes -= entry.value.bytes;
            destroy(allocator, entry.value);
        }
    }

    /// What applies before the sheet of `id`, in this order. Script can change the rules of the sheet
    /// itself and keeps its imports.
    pub fn partsOf(self: *const Table, dom: *const dom_runtime_mod.Dom, id: NodeId) []const Part {
        const imports = self.of.get(id) orelse return &.{};
        return if (imports.version == dom.sheetVersion(id)[0]) imports.parts else &.{};
    }

    /// Whether a file that was asked for did not come.
    pub fn isFileMissing(self: *const Table, id: NodeId) bool {
        return if (self.of.get(id)) |imports| imports.is_file_missing else false;
    }

    /// Check both the response before decoding and the text before keeping it.
    pub fn fits(self: *const Table, id: NodeId, len: usize) bool {
        const imports = self.of.get(id) orelse return false;
        if (len > max_bytes - imports.bytes or len > max_bytes - self.bytes) imports.full = true;
        return !imports.full;
    }

    /// Keeps the file that `asked` brought. `text` is null when there is none.
    pub fn put(self: *Table, id: NodeId, asked: []const u8, url: []const u8, text: ?[]const u8) !void {
        const imports = self.of.get(id) orelse return;
        if (imports.files.contains(asked)) return;
        const a = imports.arena.allocator();
        const key = try a.dupe(u8, asked);
        if (text) |bytes| if (self.fits(id, bytes.len)) {
            try imports.files.put(a, key, .{ .text = try a.dupe(u8, bytes), .url = try a.dupe(u8, url) });
            imports.bytes += bytes.len;
            self.bytes += bytes.len;
            return;
        };
        try imports.files.put(a, key, null);
        imports.is_file_missing = true;
    }

    /// Looks through the sheet of `id`, which is `text`. Returns the address of a file that is still to be
    /// asked for, in the memory of the table, or null when all is there.
    pub fn next(self: *Table, allocator: Allocator, id: NodeId, version: u32, text: []const u8, base: []const u8, encoding: Encoding) !?[]const u8 {
        const entry = try self.of.getOrPut(allocator, id);
        if (!entry.found_existing) {
            errdefer _ = self.of.remove(id);
            const made = try allocator.create(Imports);
            made.* = .{ .arena = .init(allocator) };
            entry.value_ptr.* = made;
        }
        const imports = entry.value_ptr.*;
        var scratch = std.heap.ArenaAllocator.init(allocator);
        defer scratch.deinit();
        var walk: Walk = .{ .table = self, .id = id, .imports = imports, .a = scratch.allocator(), .encoding = encoding };
        if (imports.root == null) imports.root = try walk.parse(text, base);
        try walk.sheet(imports.root.?, base, null, &.{}, 0);
        if (walk.missing) |url| return url;
        const a = imports.arena.allocator();
        const parts = try a.dupe(Part, walk.parts.items);
        for (parts) |*part| {
            if (part.layers) |layers| part.layers = try a.dupe(u8, layers);
            part.media = try a.dupe([]const u8, part.media);
            self.next_name += 1;
            part.name = .{ .owner = self.next_name, .version = 0 };
        }
        imports.parts = parts;
        imports.version = version;
        return null;
    }
};

const Walk = struct {
    table: *Table,
    id: NodeId,
    imports: *Imports,
    a: Allocator,
    encoding: Encoding,
    parts: std.ArrayList(Part) = .empty,
    /// The addresses of the sheets around, which cannot be imported again.
    around: [max_depth][]const u8 = undefined,
    missing: ?[]const u8 = null,
    visits: usize = 0,

    fn parse(self: *Walk, text: []const u8, base: []const u8) ![]const Rule {
        const keep = self.imports.arena.allocator();
        var rules: std.ArrayList(Rule) = .empty;
        for (try css_mod.rules.parseImports(self.a, text)) |rule| {
            const head = rule.head;
            if (head.kind == .layer_statement) {
                try rules.append(self.a, .{ .statement = try css_mod.rules.text(keep, head, &.{}, &.{}, .effective) });
                continue;
            }
            if (head.supports) |condition| {
                // It can also be a declaration without parentheses.
                const inside = try std.fmt.allocPrint(self.a, "({s})", .{condition});
                if (!css_mod.evalSupportsCondition(condition) and !css_mod.evalSupportsCondition(inside)) continue;
            }
            const full = try loads_mod.resolveIn(self.a, base, head.text, self.encoding) orelse continue;
            try rules.append(self.a, .{ .import = .{
                .url = try keep.dupe(u8, loads_mod.withoutFragment(full)),
                .layer = if (head.layer) |layer| try keep.dupe(u8, layer) else null,
                .media = if (head.list.len == 0) null else try std.mem.join(keep, ", ", head.list),
            } });
        }
        return keep.dupe(Rule, rules.items);
    }

    fn stopped(self: *const Walk) bool {
        return self.missing != null or self.visits > max_parts or self.parts.items.len == max_parts;
    }

    fn sheet(self: *Walk, rules: []const Rule, base: []const u8, layers: ?[]const u8, media: []const []const u8, depth: usize) !void {
        self.visits += 1;
        if (self.stopped() or depth == max_depth) return;
        self.around[depth] = base;
        for (rules) |rule| {
            if (self.stopped()) return;
            if (rule == .statement) {
                try self.add(rule.statement, "", layers, media);
                continue;
            }
            const head = rule.import;
            const url = head.url;
            const is_around = for (self.around[0 .. depth + 1]) |other| {
                if (std.mem.eql(u8, other, url)) break true;
            } else false;
            if (is_around) continue;
            const known = self.imports.files.getPtr(url) orelse {
                if (self.imports.files.count() >= max_files) continue;
                if (!self.table.fits(self.id, 1)) {
                    try self.table.put(self.id, url, url, null);
                    continue;
                }
                self.missing = url;
                return;
            };
            const file = if (known.*) |*file| file else continue;
            if (file.rules == null) file.rules = try self.parse(file.text, file.url);
            const inner_layers = if (head.layer) |layer| if (layers) |outer| try std.fmt.allocPrint(self.a, "{s},{s}", .{ outer, layer }) else layer else layers;
            const inner_media = if (head.media) |query| try std.mem.concat(self.a, []const u8, &.{ media, &.{query} }) else media;
            const inner = file.*;
            try self.sheet(inner.rules.?, inner.url, inner_layers, inner_media, depth + 1);
            if (self.stopped()) return;
            try self.add(inner.text, inner.url, inner_layers, inner_media);
        }
    }

    fn add(self: *Walk, text: []const u8, base: []const u8, layers: ?[]const u8, media: []const []const u8) !void {
        if (text.len == 0) return;
        try self.parts.append(self.a, .{ .text = text, .base = base, .layers = layers, .media = media, .name = undefined });
    }
};

const testing = std.testing;
const page = "https://example.org/";

test "the visit limit stops a doubled chain of 31 imports before parts fill" {
    var table: Table = .{};
    defer table.deinit(testing.allocator);
    const root = "@import '1.css'; @import '1.css';";
    for (1..32) |i| {
        const url = (try table.next(testing.allocator, 1, 0, root, page, .utf8)).?;
        var buf: [80]u8 = undefined;
        try testing.expectEqualStrings(try std.fmt.bufPrint(&buf, page ++ "{d}.css", .{i}), url);
        const text = if (i == 31) "a{}" else try std.fmt.bufPrint(&buf, "@import '{d}.css'; @import '{d}.css';", .{ i + 1, i + 1 });
        try table.put(1, url, url, text);
    }
    try testing.expect(try table.next(testing.allocator, 1, 0, root, page, .utf8) == null);
    const parts = table.of.get(1).?.parts;
    // Without a visit limit the separate output limit stops the test at max_parts.
    try testing.expect(parts.len >= max_parts - max_depth and parts.len < max_parts);
    try testing.expectEqualStrings("a{}", parts[0].text);
    try testing.expectEqualStrings("a{}", parts[1].text);
}

test "a clique of mutually importing sheets stops even with paths left" {
    var table: Table = .{};
    defer table.deinit(testing.allocator);
    var rules: std.ArrayList(u8) = .empty;
    defer rules.deinit(testing.allocator);
    for (0..15) |i| try rules.print(testing.allocator, "@import '{d}.css';", .{i});
    var count: usize = 0;
    while (try table.next(testing.allocator, 1, 0, rules.items, page, .utf8)) |url| {
        count += 1;
        try testing.expect(count <= 15);
        try table.put(1, url, url, rules.items);
    }
    try testing.expectEqual(15, count);
    const parts = table.of.get(1).?.parts;
    try testing.expect(parts.len >= max_parts - max_depth and parts.len < max_parts);
}

test "the import byte cap stops requests and is shared until the sheet leaves" {
    var table: Table = .{};
    defer table.deinit(testing.allocator);
    const root = "@import 'a'; @import 'b'; @import 'c';";
    const text = try testing.allocator.alloc(u8, 16 << 20);
    defer testing.allocator.free(text);
    @memset(text, ' ');
    @memcpy(text[0..3], "a{}");

    const first = (try table.next(testing.allocator, 1, 0, root, page, .utf8)).?;
    try table.put(1, first, first, text[0 .. text.len - 1]);
    const second = (try table.next(testing.allocator, 2, 0, root, page, .utf8)).?;
    try table.put(2, second, second, "b{}");
    try testing.expect(table.of.get(2).?.files.get(second).? == null);
    try testing.expect(try table.next(testing.allocator, 2, 0, root, page, .utf8) == null);
    try testing.expect(table.isFileMissing(2));
    const last = (try table.next(testing.allocator, 1, 0, root, page, .utf8)).?;
    try table.put(1, last, last, " ");
    try testing.expectEqual(text.len, table.bytes);
    try testing.expect(try table.next(testing.allocator, 1, 0, root, page, .utf8) == null);
    try testing.expect(table.isFileMissing(1));
    try testing.expectEqual(2, table.of.get(1).?.parts.len);
    table.drop(testing.allocator, 1);
    try testing.expectEqual(0, table.bytes);
    try testing.expect(try table.next(testing.allocator, 3, 0, root, page, .utf8) != null);
}
