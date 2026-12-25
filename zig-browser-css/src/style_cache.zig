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
    unused_sheets: usize = 0,
    current: ?Current = null,

    /// More style sheets than these are not kept when nothing uses them.
    const max_unused_sheets = 32;

    /// What decides how a style sheet is parsed.
    const Key = struct {
        text: []const u8,
        limits: stylesheet.Limits,
    };

    const KeyContext = struct {
        pub fn hash(_: KeyContext, key: Key) u64 {
            return std.hash_map.hashString(key.text);
        }

        pub fn eql(_: KeyContext, a: Key, b: Key) bool {
            return std.meta.eql(a.limits, b.limits) and std.mem.eql(u8, a.text, b.text);
        }
    };

    pub const Sheet = struct {
        sheet: StyleSheet,
        /// The parsed style sheet points into it.
        text: []const u8,
        uses: usize,
    };

    pub const Source = struct {
        text: []const u8,
        origin: cascade_mod.Origin = .author,
    };

    const Current = struct {
        set: StyleSet,
        sheets: []const *Sheet,
        origins: []const cascade_mod.Origin,
    };

    pub fn init(allocator: Allocator) StyleCache {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *StyleCache) void {
        self.dropCurrent();
        var sheets = self.sheets.valueIterator();
        while (sheets.next()) |sheet| self.destroy(sheet.*);
        self.sheets.deinit(self.allocator);
        self.* = undefined;
    }

    fn destroy(self: *StyleCache, sheet: *Sheet) void {
        sheet.sheet.deinit();
        self.allocator.free(sheet.text);
        self.allocator.destroy(sheet);
    }

    fn dropCurrent(self: *StyleCache) void {
        if (self.current) |*now| {
            now.set.deinit();
            for (now.sheets) |sheet| self.release(sheet);
            self.allocator.free(now.sheets);
            self.allocator.free(now.origins);
        }
        self.current = null;
    }

    /// The parsed style sheet, until `release`.
    pub fn acquire(self: *StyleCache, text: []const u8, limits: stylesheet.Limits) stylesheet.ParseError!*Sheet {
        const a = self.allocator;
        if (self.sheets.get(.{ .text = text, .limits = limits })) |sheet| {
            if (sheet.uses == 0) self.unused_sheets -= 1;
            sheet.uses += 1;
            return sheet;
        }
        try self.sheets.ensureUnusedCapacity(a, 1);
        const kept = try a.dupe(u8, text);
        errdefer a.free(kept);
        const sheet = try a.create(Sheet);
        errdefer a.destroy(sheet);
        sheet.* = .{ .sheet = try parser.parseStylesheet(a, kept, limits), .text = kept, .uses = 1 };
        self.sheets.putAssumeCapacityNoClobber(.{ .text = kept, .limits = limits }, sheet);
        return sheet;
    }

    pub fn release(self: *StyleCache, sheet: *Sheet) void {
        sheet.uses -= 1;
        if (sheet.uses > 0) return;
        self.unused_sheets += 1;
        if (self.unused_sheets <= max_unused_sheets) return;
        // Removing keeps the other entries in place, so the iterator stays valid.
        var entries = self.sheets.iterator();
        while (entries.next()) |entry| {
            const unused = entry.value_ptr.*;
            if (unused.uses > 0) continue;
            self.sheets.removeByPtr(entry.key_ptr);
            self.destroy(unused);
        }
        self.unused_sheets = 0;
    }

    /// The styles for a document with these style sheets. Those that do not parse are left out.
    /// The limits are for the style sheets of pages.
    pub fn begin(
        self: *StyleCache,
        sources: []const Source,
        media: media_query.MediaContext,
        limits: stylesheet.Limits,
    ) Allocator.Error!*StyleSet {
        const a = self.allocator;
        const sheets = try a.alloc(*Sheet, sources.len);
        const origins = a.alloc(cascade_mod.Origin, sources.len) catch |err| {
            a.free(sheets);
            return err;
        };
        var len: usize = 0;
        var taken = false;
        defer if (!taken) {
            for (sheets[0..len]) |sheet| self.release(sheet);
            a.free(sheets);
            a.free(origins);
        };
        for (sources) |source| {
            sheets[len] = self.acquire(source.text, if (source.origin == .user_agent) .{} else limits) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => continue,
            };
            origins[len] = source.origin;
            len += 1;
        }

        if (self.current) |*now| {
            if (std.meta.eql(now.set.cascade.media, media) and std.meta.eql(now.set.cascade.limits, limits) and
                std.mem.eql(*Sheet, now.sheets, sheets[0..len]) and std.mem.eql(cascade_mod.Origin, now.origins, origins[0..len]))
            {
                try now.set.beginPass();
                return &now.set;
            }
        }

        const list = try a.alloc(cascade_mod.StyleSheetSource, len);
        defer a.free(list);
        for (list, sheets[0..len], origins[0..len]) |*to, sheet, origin| to.* = .{ .sheet = &sheet.sheet, .origin = origin };
        const exact_sheets = try a.dupe(*Sheet, sheets[0..len]);
        errdefer a.free(exact_sheets);
        const exact_origins = try a.dupe(cascade_mod.Origin, origins[0..len]);
        errdefer a.free(exact_origins);
        const cascade = try cascade_mod.Cascade.init(a, list, media, limits);

        self.dropCurrent();
        self.current = .{ .set = .init(a, cascade), .sheets = exact_sheets, .origins = exact_origins };
        // `current` now holds the uses.
        taken = true;
        a.free(sheets);
        a.free(origins);
        const set = &self.current.?.set;
        try set.beginPass();
        return set;
    }
};
