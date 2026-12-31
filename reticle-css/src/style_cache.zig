//! Parsed style sheets and computed styles that stay from one layout to the next.

const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const parser = @import("parser.zig");
const media_query = @import("media_query.zig");
const cascade_mod = @import("cascade.zig");

const Allocator = std.mem.Allocator;
const StyleSheet = stylesheet.StyleSheet;
const StyleSet = cascade_mod.StyleSet;

pub const StyleCache = struct {
    allocator: Allocator,
    sheets: std.HashMapUnmanaged(Key, *Sheet, KeyContext, std.hash_map.default_max_load_percentage) = .empty,
    /// By `Name.owner`: what its text was parsed to.
    names: std.AutoHashMapUnmanaged(u64, Named) = .empty,
    unused_sheets: usize = 0,
    current: ?Current = null,
    /// Hashes of the texts that were refused, so that each is told of once.
    refused: std.AutoHashMapUnmanaged(u64, void) = .empty,
    news: News = .{},

    /// What happened since the owner last looked.
    pub const News = struct {
        /// Bytes of style sheets that had to be parsed.
        parsed: usize = 0,
        /// Bytes of style sheets that had to be compared with those that are known.
        read: usize = 0,
        /// Style sheets that are left out, as they or all of a document together are over the limits.
        refused: usize = 0,
    };

    /// What the style sheets that apply to one element may have together.
    pub const max_total_bytes = 16 << 20;
    const max_refused = 256;
    const max_names = 4096;

    /// Stands for the text of a style sheet, so that nobody has to look at that again: until
    /// `forgetNames` the same name has to mean the same text.
    pub const Name = struct { owner: u64, version: u64 };

    const Named = struct { version: u64, limits: stylesheet.Limits, sheet: *Sheet };

    /// More style sheets than these are not kept when nothing uses them.
    const max_unused_sheets = 32;

    /// What decides how a style sheet is parsed.
    const Key = struct {
        text: []const u8,
        limits: stylesheet.Limits,
        layers: ?[]const u8,
    };

    const KeyContext = struct {
        pub fn hash(_: KeyContext, key: Key) u64 {
            return std.hash_map.hashString(key.text);
        }

        pub fn eql(_: KeyContext, a: Key, b: Key) bool {
            if (!std.meta.eql(a.limits, b.limits) or (a.layers == null) != (b.layers == null)) return false;
            return std.mem.eql(u8, a.layers orelse "", b.layers orelse "") and std.mem.eql(u8, a.text, b.text);
        }
    };

    pub const Sheet = struct {
        sheet: StyleSheet,
        /// The parsed style sheet points into it.
        text: []const u8,
        /// The layers that an import put it into, see `parser.parseInLayers`.
        layers: ?[]const u8 = null,
        uses: usize,
    };

    pub const Source = struct {
        text: []const u8 = "",
        origin: cascade_mod.Origin = .author,
        /// One of this cache instead of `text`, which was counted already.
        sheet: ?*Sheet = null,
    };

    const Current = struct {
        set: StyleSet,
        held: Held,
        /// The shadow trees of this pass and the one before.
        trees: std.ArrayList(*HeldTree) = .empty,
        next_tree: u64 = 1,
    };

    /// Style sheets in use, in their order.
    const Held = std.MultiArrayList(struct { sheet: *Sheet, origin: cascade_mod.Origin });

    const HeldTree = struct { tree: StyleSet.Tree, held: Held, used: bool = true };

    pub fn init(allocator: Allocator) StyleCache {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *StyleCache) void {
        self.dropCurrent();
        var sheets = self.sheets.valueIterator();
        while (sheets.next()) |sheet| self.destroy(sheet.*);
        self.sheets.deinit(self.allocator);
        self.names.deinit(self.allocator);
        self.refused.deinit(self.allocator);
        self.* = undefined;
    }

    fn destroy(self: *StyleCache, sheet: *Sheet) void {
        sheet.sheet.deinit();
        self.allocator.free(sheet.text);
        if (sheet.layers) |names| self.allocator.free(names);
        self.allocator.destroy(sheet);
    }

    fn dropCurrent(self: *StyleCache) void {
        if (self.current) |*now| {
            now.set.deinit();
            for (now.trees.items) |tree| self.dropTree(tree);
            now.trees.deinit(self.allocator);
            self.drop(&now.held);
        }
        self.current = null;
    }

    fn dropTree(self: *StyleCache, tree: *HeldTree) void {
        tree.tree.cascade.deinit();
        self.drop(&tree.held);
        self.allocator.destroy(tree);
    }

    fn drop(self: *StyleCache, held: *Held) void {
        for (held.items(.sheet)) |sheet| self.release(sheet);
        held.deinit(self.allocator);
    }

    /// Those over the limits are left out.
    fn hold(self: *StyleCache, sources: []const Source, limits: stylesheet.Limits) Allocator.Error!Held {
        var held: Held = .empty;
        errdefer self.drop(&held);
        try held.ensureTotalCapacity(self.allocator, sources.len);
        var total: usize = 0;
        for (sources) |source| {
            const sheet = if (source.sheet) |sheet| self.use(sheet) else if (source.origin == .user_agent) try self.acquire(source.text, .{}) else try self.acquireNext(source.text, limits, &total) orelse continue;
            held.appendAssumeCapacity(.{ .sheet = sheet, .origin = source.origin });
        }
        return held;
    }

    fn holdSame(a: *const Held, b: *const Held) bool {
        return std.mem.eql(*Sheet, a.items(.sheet), b.items(.sheet)) and std.mem.eql(cascade_mod.Origin, a.items(.origin), b.items(.origin));
    }

    fn cascadeOf(self: *StyleCache, held: *const Held, media: media_query.MediaContext, limits: stylesheet.Limits) Allocator.Error!cascade_mod.Cascade {
        const list = try self.allocator.alloc(cascade_mod.StyleSheetSource, held.len);
        defer self.allocator.free(list);
        for (list, held.items(.sheet), held.items(.origin)) |*to, sheet, origin| to.* = .{ .sheet = &sheet.sheet, .origin = origin };
        return .init(self.allocator, list, media, limits);
    }

    pub fn takeNews(self: *StyleCache) News {
        defer self.news = .{};
        return self.news;
    }

    /// To be called when names can start to mean other texts.
    pub fn forgetNames(self: *StyleCache) void {
        self.names.clearRetainingCapacity();
    }

    /// `acquireNext` for the text that has this name, or null when that has to be looked at.
    pub fn acquireNamed(self: *StyleCache, name: Name, limits: stylesheet.Limits, total: *usize) ?*Sheet {
        const known = self.names.get(name.owner) orelse return null;
        if (known.version != name.version or !std.meta.eql(known.limits, limits)) return null;
        if (known.sheet.text.len > max_total_bytes - total.*) return null;
        total.* += known.sheet.text.len;
        return self.use(known.sheet);
    }

    pub fn giveName(self: *StyleCache, name: Name, limits: stylesheet.Limits, sheet: *Sheet) Allocator.Error!void {
        if (self.names.count() >= max_names) self.names.clearRetainingCapacity();
        try self.names.put(self.allocator, name.owner, .{ .version = name.version, .limits = limits, .sheet = sheet });
    }

    fn use(self: *StyleCache, sheet: *Sheet) *Sheet {
        if (sheet.uses == 0) self.unused_sheets -= 1;
        sheet.uses += 1;
        return sheet;
    }

    fn refuse(self: *StyleCache, text: []const u8) Allocator.Error!void {
        self.news.read +|= text.len;
        if (self.refused.count() >= max_refused) self.refused.clearRetainingCapacity();
        const known = try self.refused.getOrPut(self.allocator, std.hash_map.hashString(text));
        if (!known.found_existing) self.news.refused += 1;
    }

    /// `acquire` for the next style sheet of a page of which `total` bytes apply already. Null
    /// for one that is left out.
    pub fn acquireNext(self: *StyleCache, text: []const u8, limits: stylesheet.Limits, total: *usize) Allocator.Error!?*Sheet {
        return self.acquireImport(text, null, limits, total);
    }

    /// `acquireNext` for a style sheet that an import puts into `layers`.
    pub fn acquireImport(self: *StyleCache, text: []const u8, layers: ?[]const u8, limits: stylesheet.Limits, total: *usize) Allocator.Error!?*Sheet {
        if (text.len > max_total_bytes - total.*) {
            try self.refuse(text);
            return null;
        }
        total.* += text.len;
        return try self.acquireIn(text, layers, limits);
    }

    /// The parsed style sheet, until `release`. One over the limits has no rules.
    pub fn acquire(self: *StyleCache, text: []const u8, limits: stylesheet.Limits) Allocator.Error!*Sheet {
        return self.acquireIn(text, null, limits);
    }

    fn acquireIn(self: *StyleCache, text: []const u8, layers: ?[]const u8, limits: stylesheet.Limits) Allocator.Error!*Sheet {
        const a = self.allocator;
        self.news.read +|= text.len;
        if (self.sheets.get(.{ .text = text, .limits = limits, .layers = layers })) |sheet| return self.use(sheet);
        try self.sheets.ensureUnusedCapacity(a, 1);
        const kept = try a.dupe(u8, text);
        errdefer a.free(kept);
        const kept_layers = if (layers) |names| try a.dupe(u8, names) else null;
        errdefer if (kept_layers) |names| a.free(names);
        const sheet = try a.create(Sheet);
        errdefer a.destroy(sheet);
        const parsed = parser.parseInLayers(a, kept, limits, kept_layers) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => empty: {
                try self.refuse(text);
                break :empty parser.parseStylesheet(a, "", .{}) catch |failure| return @errorCast(failure);
            },
        };
        self.news.parsed += text.len;
        sheet.* = .{ .sheet = parsed, .text = kept, .layers = kept_layers, .uses = 1 };
        self.sheets.putAssumeCapacityNoClobber(.{ .text = kept, .limits = limits, .layers = kept_layers }, sheet);
        return sheet;
    }

    pub fn release(self: *StyleCache, sheet: *Sheet) void {
        sheet.uses -= 1;
        if (sheet.uses > 0) return;
        self.unused_sheets += 1;
        if (self.unused_sheets <= max_unused_sheets) return;
        // Removing keeps the other entries in place, so the iterators stay valid.
        var names = self.names.iterator();
        while (names.next()) |entry| if (entry.value_ptr.sheet.uses == 0) self.names.removeByPtr(entry.key_ptr);
        var entries = self.sheets.iterator();
        while (entries.next()) |entry| {
            const unused = entry.value_ptr.*;
            if (unused.uses > 0) continue;
            self.sheets.removeByPtr(entry.key_ptr);
            self.destroy(unused);
        }
        self.unused_sheets = 0;
    }

    /// The styles for a document with these style sheets. Those over the limits are left out.
    /// The limits are for the style sheets of pages.
    pub fn begin(
        self: *StyleCache,
        sources: []const Source,
        media: media_query.MediaContext,
        limits: stylesheet.Limits,
    ) Allocator.Error!*StyleSet {
        var held = try self.hold(sources, limits);
        var is_kept = false;
        defer if (!is_kept) self.drop(&held);

        if (self.current) |*now| {
            if (std.meta.eql(now.set.cascade.media, media) and std.meta.eql(now.set.cascade.limits, limits) and holdSame(&now.held, &held)) {
                try now.set.beginPass();
                var i = now.trees.items.len;
                while (i > 0) {
                    i -= 1;
                    const tree = now.trees.items[i];
                    if (tree.used) tree.used = false else self.dropTree(now.trees.swapRemove(i));
                }
                return &now.set;
            }
        }

        const cascade = try self.cascadeOf(&held, media, limits);
        self.dropCurrent();
        self.current = .{ .set = .init(self.allocator, cascade), .held = held };
        // `current` now holds the uses.
        is_kept = true;
        const set = &self.current.?.set;
        try set.beginPass();
        return set;
    }

    /// The rules of a shadow tree with these style sheets of authors, under those of the browser that
    /// `begin` was given. They stay until it is called again.
    pub fn treeOf(self: *StyleCache, sources: []const Source) Allocator.Error!*const StyleSet.Tree {
        const a = self.allocator;
        const now = &self.current.?;
        var all: std.ArrayList(Source) = try .initCapacity(a, now.held.len + sources.len);
        defer all.deinit(a);
        for (now.held.items(.sheet), now.held.items(.origin)) |sheet, origin| {
            if (origin == .user_agent) all.appendAssumeCapacity(.{ .sheet = sheet, .origin = origin });
        }
        all.appendSliceAssumeCapacity(sources);

        const cascade = &now.set.cascade;
        var held = try self.hold(all.items, cascade.limits);
        var is_kept = false;
        defer if (!is_kept) self.drop(&held);
        for (now.trees.items) |known| if (holdSame(&known.held, &held)) {
            known.used = true;
            return &known.tree;
        };

        try now.trees.ensureUnusedCapacity(a, 1);
        const made = try a.create(HeldTree);
        errdefer a.destroy(made);
        made.* = .{ .tree = .{ .cascade = try self.cascadeOf(&held, cascade.media, cascade.limits), .id = now.next_tree }, .held = held };
        // `trees` now holds the uses.
        is_kept = true;
        now.next_tree += 1;
        now.trees.appendAssumeCapacity(made);
        return &made.tree;
    }
};
