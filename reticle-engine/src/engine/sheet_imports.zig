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

/// The numbers of `Name.owner` from here on are for imported sheets.
const first_name: u64 = 1 << 40;

/// A sheet that comes before the rules of the sheet that imports it.
pub const Part = struct {
    text: []const u8,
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
};

/// Of one element.
const Imports = struct {
    arena: std.heap.ArenaAllocator,
    /// By the address that was asked for. Null for one that did not come.
    files: std.StringHashMapUnmanaged(?File) = .empty,
    parts: []const Part = &.{},
    /// `sheet_version` of the element when all was there.
    version: ?u32 = null,
    is_file_missing: bool = false,
};

pub const Table = struct {
    of: std.AutoHashMapUnmanaged(NodeId, *Imports) = .empty,
    next_name: u64 = first_name,

    pub fn clear(self: *Table, allocator: Allocator) void {
        var all = self.of.valueIterator();
        while (all.next()) |imports| destroy(allocator, imports.*);
        self.of.clearRetainingCapacity();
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
        if (self.of.fetchRemove(id)) |entry| destroy(allocator, entry.value);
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

    /// Keeps the file that `asked` brought. `text` is null when there is none.
    pub fn put(self: *Table, id: NodeId, asked: []const u8, url: []const u8, text: ?[]const u8) !void {
        const imports = self.of.get(id) orelse return;
        const a = imports.arena.allocator();
        const key = try a.dupe(u8, asked);
        const file: ?File = if (text) |bytes| .{ .text = try a.dupe(u8, bytes), .url = try a.dupe(u8, url) } else null;
        try imports.files.put(a, key, file);
        imports.is_file_missing = imports.is_file_missing or text == null;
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
        var walk: Walk = .{ .table = self, .imports = imports, .a = imports.arena.allocator(), .encoding = encoding };
        try walk.sheet(text, base, null, &.{}, 0);
        if (walk.missing) |url| return url;
        imports.parts = walk.parts.items;
        imports.version = version;
        return null;
    }
};

const Walk = struct {
    table: *Table,
    imports: *Imports,
    a: Allocator,
    encoding: Encoding,
    parts: std.ArrayList(Part) = .empty,
    /// The addresses of the sheets around, which cannot be imported again.
    around: [max_depth][]const u8 = undefined,
    missing: ?[]const u8 = null,

    fn sheet(self: *Walk, text: []const u8, base: []const u8, layers: ?[]const u8, media: []const []const u8, depth: usize) !void {
        if (depth == max_depth) return;
        self.around[depth] = base;
        for (try css_mod.rules.parseImports(self.a, text)) |rule| {
            const head = rule.head;
            if (head.kind == .layer_statement) {
                try self.add(try css_mod.rules.text(self.a, head, &.{}, &.{}, .effective), layers, media);
                continue;
            }
            if (head.supports) |condition| {
                // It can also be a declaration without parentheses.
                const inside = try std.fmt.allocPrint(self.a, "({s})", .{condition});
                if (!css_mod.evalSupportsCondition(condition) and !css_mod.evalSupportsCondition(inside)) continue;
            }
            const full = try loads_mod.resolveIn(self.a, base, head.text, self.encoding) orelse continue;
            const url = loads_mod.withoutFragment(full);
            const is_around = for (self.around[0 .. depth + 1]) |other| {
                if (std.mem.eql(u8, other, url)) break true;
            } else false;
            if (is_around) continue;
            const known = self.imports.files.get(url) orelse {
                if (self.imports.files.count() >= max_files) continue;
                self.missing = url;
                return;
            };
            const file = known orelse continue;
            const inner_layers = if (head.layer) |layer| if (layers) |outer| try std.fmt.allocPrint(self.a, "{s},{s}", .{ outer, layer }) else layer else layers;
            const inner_media = if (head.list.len == 0) media else try std.mem.concat(self.a, []const u8, &.{ media, &.{try std.mem.join(self.a, ", ", head.list)} });
            try self.sheet(file.text, file.url, inner_layers, inner_media, depth + 1);
            if (self.missing != null) return;
            try self.add(file.text, inner_layers, inner_media);
        }
    }

    fn add(self: *Walk, text: []const u8, layers: ?[]const u8, media: []const []const u8) !void {
        if (text.len == 0 or self.parts.items.len == max_parts) return;
        self.table.next_name += 1;
        try self.parts.append(self.a, .{ .text = text, .layers = layers, .media = media, .name = .{ .owner = self.table.next_name, .version = 0 } });
    }
};
